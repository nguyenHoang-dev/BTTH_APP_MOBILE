import 'package:flutter/foundation.dart';

import '../core/errors/app_exception.dart';
import '../models/ai_explanation.dart';
import '../models/localized_text.dart';
import '../models/mock_interview.dart';
import '../models/question.dart';
import '../models/quiz_result.dart';
import '../services/api_client.dart';
import 'demo_ai_repository.dart';

/// Hợp đồng gọi AI giải thích câu hỏi.
abstract interface class AIRepository {
  Future<AIExplanation> explainAnswer(UserAnswer answer, {required AppLanguage language});
}

/// Hợp đồng AI Mock Interviewer (tách riêng để không phá vỡ mock/fake của AIRepository).
abstract interface class MockInterviewGateway {
  Future<InterviewQuestionPrompt> askInterviewQuestion({
    required UserAnswer answer,
    required AppLanguage language,
    required InterviewLevel level,
    required int round,
    List<String> previousQuestions = const [],
  });

  Future<InterviewEvaluation> evaluateInterviewAnswer({
    required UserAnswer answer,
    required AppLanguage language,
    required InterviewLevel level,
    required int round,
    required String interviewQuestion,
    required String candidateAnswer,
  });
}

/// Bản triển khai chính:
///  - Demo Mode BẬT  -> trả mock data (không gọi mạng).
///  - Demo Mode TẮT  -> POST {baseUrl}/api/explain (timeout 15s qua ApiClient).
///  - Mất mạng/timeout & [fallbackToDemo] = true -> tự trả mock data kèm thông báo.
class AIRepositoryImpl implements AIRepository, MockInterviewGateway {
  AIRepositoryImpl({
    required ApiClient apiClient,
    required ValueGetter<bool> isDemoMode,
    AIRepository? demoRepository,
    this.fallbackToDemo = true,
  })  : _api = apiClient,
        _isDemoMode = isDemoMode, // ignore: prefer_initializing_formals
        _demo = demoRepository ?? DemoAIRepository();

  final ApiClient _api;
  final ValueGetter<bool> _isDemoMode;
  final AIRepository _demo;
  final bool fallbackToDemo;

  static const String explainPath = '/api/explain';
  static const String ocrQuestionsPath = '/api/explain/ocr-questions';
  static const String studyPlanPath = '/api/explain/study-plan';
  static const String mockInterviewPath = '/api/explain/mock-interview';

  @override
  Future<AIExplanation> explainAnswer(UserAnswer answer, {required AppLanguage language}) async {
    if (_isDemoMode()) {
      return _demo.explainAnswer(answer, language: language);
    }

    try {
      final json = await _api.post(explainPath, body: buildRequestBody(answer, language));
      final parsed = AIExplanation.fromJson(json);
      // Nếu server đang chạy ở chế độ Demo (chưa có GEMINI_API_KEY) và câu hỏi có sẵn
      // lời giải thích tĩnh chính xác trong ngân hàng câu hỏi, kết hợp để hiển thị sâu sắc hơn.
      final lang = language == AppLanguage.en ? AppLanguage.en : AppLanguage.vi;
      final staticExplain = answer.question.explanation?.resolve(lang);
      if (parsed.isDemo && staticExplain != null && staticExplain.trim().isNotEmpty) {
        return AIExplanation(
          whyWrong: parsed.whyWrong,
          correctExplanation: '$staticExplain\n\n${parsed.correctExplanation}',
          example: parsed.example,
          tip: parsed.tip,
          source: parsed.source,
          notice: parsed.notice,
        );
      }
      return parsed;
    } on AppException catch (e) {
      if (fallbackToDemo && e.isConnectivityIssue) {
        final demo = await _demo.explainAnswer(answer, language: language);
        return demo.copyWith(notice: '${e.message}\n→ Đang hiển thị dữ liệu Demo.');
      }
      rethrow;
    }
  }

  /// Tách riêng để unit test được định dạng request gửi lên server.
  @visibleForTesting
  static Map<String, dynamic> buildRequestBody(UserAnswer answer, AppLanguage language) {
    // Server chỉ cần 1 ngôn ngữ; chế độ song ngữ => giải thích bằng tiếng Việt.
    final lang = language == AppLanguage.en ? AppLanguage.en : AppLanguage.vi;
    final q = answer.question;
    final selected = answer.selectedIndex >= 0 && answer.selectedIndex < q.options.length
        ? q.options[answer.selectedIndex].resolve(lang)
        : (lang == AppLanguage.en ? '(No answer)' : '(Không trả lời)');
    return {
      'question': q.content.resolve(lang),
      'options': q.options.map((o) => o.resolve(lang)).toList(),
      'selectedAnswer': selected,
      'correctAnswer': q.correctOption.resolve(lang),
      'language': lang.code,
      'category': q.category.toLowerCase(),
    };
  }

  static const int maxOcrQuestions = 20;

  /// Gửi văn bản trích xuất từ OCR lên Server AI để sinh bộ câu hỏi trắc nghiệm song ngữ.
  /// [count] = 0: Tự động nhận diện và tạo toàn bộ câu có trong ảnh OCR (tối đa 20).
  Future<({String source, List<Question> questions, String? notice})> generateQuestionsFromOcr({
    required String ocrText,
    required String category,
    int count = 0,
  }) async {
    final safeCount = count <= 0 ? 0 : (count > maxOcrQuestions ? maxOcrQuestions : count);
    if (_isDemoMode()) {
      return (
        source: 'demo',
        questions: buildDemoOcrQuestions(
          ocrText: ocrText,
          category: category,
          count: safeCount,
        ),
        notice: 'Đang bật "Chế độ Demo AI" ở màn hình chính.',
      );
    }

    String? fallbackNotice;
    try {
      final json = await _api.post(
        ocrQuestionsPath,
        body: {
          'ocrText': ocrText,
          'category': category,
          'count': safeCount,
        },
      );
      final rawList = json['questions'];
      final source = (json['source'] ?? 'gemini').toString();
      if (rawList is List && rawList.isNotEmpty) {
        final parsed = <Question>[];
        for (var i = 0; i < rawList.length; i++) {
          final item = rawList[i];
          if (item is! Map) continue;
          final question = _parseOcrQuestionItem(
            Map<String, dynamic>.from(item),
            index: i,
            fallbackCategory: category,
          );
          if (question != null) {
            parsed.add(question);
          }
        }
        if (parsed.isNotEmpty) {
          return (
            source: source,
            questions: parsed,
            notice: source == 'gemini'
                ? null
                : 'Máy chủ AI hiện đang ở Chế độ Demo.',
          );
        }
      }
      fallbackNotice = 'Máy chủ AI không trả về câu hỏi hợp lệ.\n→ Đang hiển thị bộ câu hỏi Demo.';
    } on AppException catch (e) {
      debugPrint('[AIRepository] generateQuestionsFromOcr AppException: ${e.message}');
      fallbackNotice = '${e.message}\n→ Đang hiển thị bộ câu hỏi Demo.';
    } catch (e) {
      debugPrint('[AIRepository] generateQuestionsFromOcr error: $e');
      fallbackNotice = 'Không kết nối được tới máy chủ AI.\n→ Đang hiển thị bộ câu hỏi Demo.';
    }
    return (
      source: 'demo',
      questions: buildDemoOcrQuestions(
        ocrText: ocrText,
        category: category,
        count: safeCount,
      ),
      notice: fallbackNotice,
    );
  }

  static Question? _parseOcrQuestionItem(
    Map<String, dynamic> map, {
    required int index,
    required String fallbackCategory,
  }) {
    final qRaw = map['question'] ?? map['q'] ?? map['content'];
    final optsRaw = map['options'] ?? map['o'];
    if (qRaw is! Map || optsRaw is! List) return null;

    final qVi = (qRaw['vi'] ?? qRaw['en'] ?? '').toString().trim();
    final qEn = (qRaw['en'] ?? qRaw['vi'] ?? '').toString().trim();
    if (qVi.isEmpty && qEn.isEmpty) return null;

    final options = <LocalizedText>[];
    for (final e in optsRaw) {
      if (e is Map) {
        final oVi = (e['vi'] ?? e['en'] ?? '').toString().trim();
        final oEn = (e['en'] ?? e['vi'] ?? '').toString().trim();
        if (oVi.isNotEmpty || oEn.isNotEmpty) {
          options.add(LocalizedText(vi: oVi.isNotEmpty ? oVi : oEn, en: oEn.isNotEmpty ? oEn : oVi));
        }
      } else if (e != null && '$e'.trim().isNotEmpty) {
        final text = '$e'.trim();
        options.add(LocalizedText(vi: text, en: text));
      }
    }
    if (options.length < 2) return null;

    final rawIdx = map['correctIndex'] ?? map['c'] ?? 0;
    final parsedIdx = rawIdx is int ? rawIdx : (int.tryParse('$rawIdx') ?? 0);
    final correctIndex =
        (parsedIdx >= 0 && parsedIdx < options.length) ? parsedIdx : 0;

    final expRaw = map['explanation'] ?? map['exp'];
    LocalizedText? explanation;
    if (expRaw is Map) {
      final eVi = (expRaw['vi'] ?? expRaw['en'] ?? '').toString().trim();
      final eEn = (expRaw['en'] ?? expRaw['vi'] ?? '').toString().trim();
      if (eVi.isNotEmpty || eEn.isNotEmpty) {
        explanation = LocalizedText(
          vi: eVi.isNotEmpty ? eVi : eEn,
          en: eEn.isNotEmpty ? eEn : eVi,
        );
      }
    }

    final catRaw = (map['category'] ?? fallbackCategory).toString().trim();
    return Question(
      id: (map['id'] is int) ? map['id'] as int : 901 + index,
      category: catRaw.isNotEmpty ? catRaw : fallbackCategory,
      content: LocalizedText(
        vi: qVi.isNotEmpty ? qVi : qEn,
        en: qEn.isNotEmpty ? qEn : qVi,
      ),
      options: List.unmodifiable(options),
      correctIndex: correctIndex,
      explanation: explanation,
    );
  }

  /// Kiểm tra category có thuộc môn Tiếng Anh hay không.
  static bool isEnglishCategory(String category) {
    final lower = category.toLowerCase();
    return lower.contains('tiếng anh') ||
        lower.contains('english') ||
        lower.contains('grammar') ||
        lower.contains('vocabulary');
  }

  /// Ước lượng số câu hỏi đánh số có sẵn trong văn bản OCR (ví dụ: 1., Câu 2:, Question 3...).
  static int estimateQuestionCountFromOcr(String ocrText) {
    final trimmed = ocrText.trim();
    if (trimmed.isEmpty) return 0;

    final numbers = <int>{};
    final lineStartRegex = RegExp(
      r'^(?:(?:câu|question|q\.?)\s*)?(\d{1,2})\s*[.:)\]-]\s*[A-Za-zÀ-ỹ"_(\[]',
      caseSensitive: false,
    );
    final inlineKeywordRegex = RegExp(
      r'\b(?:câu|question)\s+(\d{1,2})\b',
      caseSensitive: false,
    );

    for (final rawLine in trimmed.split('\n')) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;
      final startMatch = lineStartRegex.firstMatch(line);
      if (startMatch != null) {
        final n = int.tryParse(startMatch.group(1) ?? '');
        if (n != null && n >= 1 && n <= 30) numbers.add(n);
      }
      for (final inlineMatch in inlineKeywordRegex.allMatches(line)) {
        final n = int.tryParse(inlineMatch.group(1) ?? '');
        if (n != null && n >= 1 && n <= 30) numbers.add(n);
      }
    }

    if (numbers.length < 2) return 0;
    return numbers.length > maxOcrQuestions ? maxOcrQuestions : numbers.length;
  }

  static List<Question> buildDemoOcrQuestions({
    required String ocrText,
    required String category,
    int count = 0,
  }) {
    final isEnglish = isEnglishCategory(category);
    final snippet = ocrText.trim().isEmpty
        ? (isEnglish ? 'English Grammar & Vocabulary' : 'Flutter Widget & State')
        : ocrText.trim().split('\n').first;
    final shortSnippet =
        snippet.length > 55 ? '${snippet.substring(0, 55)}...' : snippet;

    final estimated = estimateQuestionCountFromOcr(ocrText);
    final resolvedCount = count >= 1
        ? (count > maxOcrQuestions ? maxOcrQuestions : count)
        : (estimated >= 2 ? estimated : 5);

    final baseBank = isEnglish
        ? [
            Question(
              id: 901,
              category: category,
              content: LocalizedText(
                vi: 'Từ văn bản OCR "$shortSnippet", thì nào diễn tả hành động đã hoàn tất trước một mốc thời gian trong quá khứ?',
                en: 'From the OCR text "$shortSnippet", which tense describes an action completed before a past time?',
              ),
              options: const [
                LocalizedText(vi: 'Past Perfect (Quá khứ hoàn thành)', en: 'Past Perfect'),
                LocalizedText(vi: 'Present Continuous (Hiện tại tiếp diễn)', en: 'Present Continuous'),
                LocalizedText(vi: 'Future Simple (Tương lai đơn)', en: 'Future Simple'),
                LocalizedText(vi: 'Present Simple (Hiện tại đơn)', en: 'Present Simple'),
              ],
              correctIndex: 0,
              explanation: const LocalizedText(
                vi: 'Thì Past Perfect (had + V3/ed) diễn tả hành động xảy ra trước một hành động hoặc thời điểm khác trong quá khứ.',
                en: 'Past Perfect (had + past participle) expresses an action completed prior to another past time or event.',
              ),
            ),
            Question(
              id: 902,
              category: category,
              content: const LocalizedText(
                vi: 'Trong câu điều kiện loại 2 (Second Conditional), động từ ở mệnh đề "If" chia ở thì nào?',
                en: 'In a Second Conditional sentence, which tense is used in the "If" clause?',
              ),
              options: const [
                LocalizedText(vi: 'Present Simple (Hiện tại đơn)', en: 'Present Simple'),
                LocalizedText(vi: 'Past Simple (Quá khứ đơn)', en: 'Past Simple'),
                LocalizedText(vi: 'Present Perfect (Hiện tại hoàn thành)', en: 'Present Perfect'),
                LocalizedText(vi: 'Future Continuous (Tương lai tiếp diễn)', en: 'Future Continuous'),
              ],
              correctIndex: 1,
              explanation: const LocalizedText(
                vi: 'Câu điều kiện loại 2 dùng Past Simple ở mệnh đề If để nói về giả định không có thật ở hiện tại.',
                en: 'Second Conditional uses Past Simple in the if-clause for unreal present situations.',
              ),
            ),
            Question(
              id: 903,
              category: category,
              content: const LocalizedText(
                vi: 'Cặp từ nào sau đây đồng nghĩa (synonyms) với nhau?',
                en: 'Which pair of words are synonyms?',
              ),
              options: const [
                LocalizedText(vi: 'mở rộng — thu hẹp (trái nghĩa)', en: 'expand — shrink'),
                LocalizedText(vi: 'thiết yếu — cực kỳ quan trọng', en: 'essential — crucial'),
                LocalizedText(vi: 'cổ đại — hiện đại (trái nghĩa)', en: 'ancient — modern'),
                LocalizedText(vi: 'chấp nhận — từ chối (trái nghĩa)', en: 'accept — refuse'),
              ],
              correctIndex: 1,
              explanation: const LocalizedText(
                vi: '"Essential" và "crucial" đều có nghĩa là thiết yếu, rất quan trọng.',
                en: '"Essential" and "crucial" both mean extremely important or necessary.',
              ),
            ),
            Question(
              id: 904,
              category: category,
              content: const LocalizedText(
                vi: 'Chọn giới từ đúng: "She is interested _____ learning English."',
                en: 'Choose the correct preposition: "She is interested _____ learning English."',
              ),
              options: const [
                LocalizedText(vi: 'on (trên)', en: 'on'),
                LocalizedText(vi: 'at (tại)', en: 'at'),
                LocalizedText(vi: 'in (hứng thú với)', en: 'in'),
                LocalizedText(vi: 'for (cho)', en: 'for'),
              ],
              correctIndex: 2,
              explanation: const LocalizedText(
                vi: 'Cấu trúc "be interested in + V-ing/N" nghĩa là quan tâm, thích thú điều gì.',
                en: 'The adjective "interested" takes the preposition "in" before a noun or gerund.',
              ),
            ),
            Question(
              id: 905,
              category: category,
              content: const LocalizedText(
                vi: 'Chọn dạng bị động đúng của câu: "They built this bridge in 2020."',
                en: 'Choose the correct passive form of: "They built this bridge in 2020."',
              ),
              options: const [
                LocalizedText(vi: 'Cây cầu được xây (sai thì hiện tại)', en: 'This bridge is built in 2020.'),
                LocalizedText(vi: 'Cây cầu đã được xây vào năm 2020', en: 'This bridge was built in 2020.'),
                LocalizedText(vi: 'Sai cấu trúc bị động', en: 'This bridge has built in 2020.'),
                LocalizedText(vi: 'Sai hòa hợp chủ ngữ số ít', en: 'This bridge were built in 2020.'),
              ],
              correctIndex: 1,
              explanation: const LocalizedText(
                vi: 'Câu bị động thì Quá khứ đơn với chủ ngữ số ít dùng "was + V3/ed".',
                en: 'Past Simple passive with a singular subject requires "was + past participle".',
              ),
            ),
            Question(
              id: 906,
              category: category,
              content: const LocalizedText(
                vi: 'Chọn đại từ quan hệ đúng: "The student _____ won the prize is my friend."',
                en: 'Choose the correct relative pronoun: "The student _____ won the prize is my friend."',
              ),
              options: const [
                LocalizedText(vi: 'which (dùng cho vật)', en: 'which'),
                LocalizedText(vi: 'who (dùng cho người làm chủ ngữ)', en: 'who'),
                LocalizedText(vi: 'whose (chỉ sở hữu)', en: 'whose'),
                LocalizedText(vi: 'where (chỉ nơi chốn)', en: 'where'),
              ],
              correctIndex: 1,
              explanation: const LocalizedText(
                vi: '"Who" thay cho danh từ chỉ người và làm chủ ngữ trong mệnh đề quan hệ.',
                en: '"Who" refers to people and serves as the subject of the relative clause.',
              ),
            ),
          ]
        : [
            Question(
              id: 901,
              category: category,
              content: LocalizedText(
                vi: 'Từ đoạn mã OCR "$shortSnippet", phương thức nào thông báo cho Flutter vẽ lại giao diện khi trạng thái thay đổi?',
                en: 'From the OCR snippet "$shortSnippet", which method notifies Flutter to rebuild the UI when state changes?',
              ),
              options: const [
                LocalizedText(vi: 'setState() / notifyListeners()', en: 'setState() / notifyListeners()'),
                LocalizedText(vi: 'dispose() / deactivate()', en: 'dispose() / deactivate()'),
                LocalizedText(vi: 'main() / runApp()', en: 'main() / runApp()'),
                LocalizedText(vi: 'debugPrint()', en: 'debugPrint()'),
              ],
              correctIndex: 0,
              explanation: const LocalizedText(
                vi: 'setState() trong StatefulWidget và notifyListeners() trong ChangeNotifier giúp đánh dấu Element là dirty để Flutter dựng lại frame tiếp theo.',
                en: 'setState() and notifyListeners() mark dependent elements dirty for rebuilding in the next frame.',
              ),
            ),
            Question(
              id: 902,
              category: category,
              content: const LocalizedText(
                vi: 'Khi tối ưu đoạn code Flutter trích xuất từ ảnh OCR, từ khóa nào giúp tái sử dụng Widget tại thời điểm biên dịch?',
                en: 'When optimizing the OCR-extracted Flutter code, which keyword enables compile-time widget reuse?',
              ),
              options: const [
                LocalizedText(vi: 'var', en: 'var'),
                LocalizedText(vi: 'const', en: 'const'),
                LocalizedText(vi: 'late', en: 'late'),
                LocalizedText(vi: 'dynamic', en: 'dynamic'),
              ],
              correctIndex: 1,
              explanation: const LocalizedText(
                vi: 'Từ khóa const giúp Flutter không tạo lại instance mới của Widget mỗi khi hàm build() của widget cha chạy lại.',
                en: 'The const keyword prevents Flutter from allocating a new widget instance on parent rebuilds.',
              ),
            ),
            Question(
              id: 903,
              category: category,
              content: const LocalizedText(
                vi: 'Để giải phóng tài nguyên (Timer, TextEditingController, TextRecognizer) sau khi thoát màn hình, ta cần đặt lệnh hủy ở đâu?',
                en: 'To release resources (Timer, TextEditingController, TextRecognizer) when leaving a screen, where should cleanup code be placed?',
              ),
              options: const [
                LocalizedText(vi: 'Trong hàm initState()', en: 'Inside initState()'),
                LocalizedText(vi: 'Trong hàm build()', en: 'Inside build()'),
                LocalizedText(vi: 'Trong hàm dispose()', en: 'Inside dispose()'),
                LocalizedText(vi: 'Trong hàm createState()', en: 'Inside createState()'),
              ],
              correctIndex: 2,
              explanation: const LocalizedText(
                vi: 'Hàm dispose() được gọi khi State bị gỡ vĩnh viễn khỏi cây Widget, là nơi bắt buộc để đóng controller và tránh rò rỉ bộ nhớ.',
                en: 'dispose() is called when the State object is permanently removed from the tree, preventing memory leaks.',
              ),
            ),
            Question(
              id: 904,
              category: category,
              content: const LocalizedText(
                vi: 'Trong Provider, phương thức nào chỉ đọc instance bên trong onPressed mà không đăng ký rebuild Widget?',
                en: 'In Provider, which method reads the instance inside onPressed without subscribing to widget rebuilds?',
              ),
              options: const [
                LocalizedText(vi: 'context.watch<T>()', en: 'context.watch<T>()'),
                LocalizedText(vi: 'context.read<T>()', en: 'context.read<T>()'),
                LocalizedText(vi: 'Consumer<T>', en: 'Consumer<T>'),
                LocalizedText(vi: 'InheritedWidget', en: 'InheritedWidget'),
              ],
              correctIndex: 1,
              explanation: const LocalizedText(
                vi: 'context.read<T>() chỉ lấy tham chiếu một lần cho sự kiện nhấn nút và không gây lỗi rebuild trong callback.',
                en: 'context.read<T>() accesses the provider once for event callbacks without listening to updates.',
              ),
            ),
            Question(
              id: 905,
              category: category,
              content: const LocalizedText(
                vi: 'Widget nào trong Flutter 3.16+ thay thế WillPopScope để chặn thao tác quay lại màn hình?',
                en: 'Which widget in Flutter 3.16+ replaces WillPopScope to intercept back navigation?',
              ),
              options: const [
                LocalizedText(vi: 'PopScope', en: 'PopScope'),
                LocalizedText(vi: 'SafeArea', en: 'SafeArea'),
                LocalizedText(vi: 'IgnorePointer', en: 'IgnorePointer'),
                LocalizedText(vi: 'Hero', en: 'Hero'),
              ],
              correctIndex: 0,
              explanation: const LocalizedText(
                vi: 'PopScope hỗ trợ predictive back gesture trên Android mới và thay thế WillPopScope.',
                en: 'PopScope supports Android predictive back gestures and replaces WillPopScope.',
              ),
            ),
          ];

    return List<Question>.generate(resolvedCount, (i) {
      final base = baseBank[i % baseBank.length];
      final round = i ~/ baseBank.length;
      return Question(
        id: 901 + i,
        category: base.category,
        content: round == 0
            ? base.content
            : LocalizedText(
                vi: '[Mở rộng #${i + 1}] ${base.content.vi}',
                en: '[Extra #${i + 1}] ${base.content.en}',
              ),
        options: base.options,
        correctIndex: base.correctIndex,
        explanation: base.explanation,
      );
    }, growable: false);
  }

  /// Gửi bảng thống kê 20 khối kiến thức lên AI để tạo Lộ trình ôn tập cá nhân hóa.
  Future<({String source, String summary, List<String> schedule, String tip})>
      generateStudyPlan(List<CategoryStat> stats) async {
    final sorted = [...stats]..sort((a, b) => a.accuracy.compareTo(b.accuracy));
    final weakestNames = sorted
        .take(3)
        .map((s) => '${s.category} (${(s.accuracy * 100).round()}%)')
        .toList();

    final fallback = (
      source: 'demo',
      summary: weakestNames.isNotEmpty
          ? 'Phân tích năng lực: Cần ưu tiên củng cố ${weakestNames.join(", ")}.'
          : 'Bạn đang duy trì phong độ ổn định trên các khối kiến thức đã học.',
      schedule: <String>[
        'Giai đoạn 1 (Ngày 1-2): Vào Chế độ Luyện tập lọc riêng khối "${sorted.isNotEmpty ? sorted.first.category : "Khối 1. Ngôn ngữ Dart"}" và dùng Gia sư AI giải thích từng câu sai.',
        'Giai đoạn 2 (Ngày 3-4): Vào mục "Ôn lại các câu đã làm sai" (Mistake Bank) làm lại cho tới khi xoá hết danh sách câu sai trong SQLite.',
        'Giai đoạn 3 (Ngày 5): Thi thử tổng hợp 3 học phần để nâng tỷ lệ chính xác toàn diện lên trên 85%.',
      ],
      tip: 'Hãy chú ý các câu hỏi tình huống về vòng đời State, bất đồng bộ Future/async-await và quản lý trạng thái Provider.',
    );

    if (_isDemoMode() || stats.isEmpty) {
      return fallback;
    }

    try {
      final json = await _api.post(
        studyPlanPath,
        body: {
          'stats': [
            for (final s in stats)
              {
                'category': s.category,
                'correct': s.correct,
                'total': s.total,
                'accuracy': s.accuracy,
              },
          ],
        },
      );
      final summary = (json['summary'] ?? '').toString().trim();
      final rawSchedule = json['schedule'];
      final tip = (json['tip'] ?? fallback.tip).toString().trim();
      final source = (json['source'] ?? 'gemini').toString();
      if (summary.isNotEmpty && rawSchedule is List && rawSchedule.isNotEmpty) {
        return (
          source: source,
          summary: summary,
          schedule: rawSchedule.map((e) => '$e').toList(growable: false),
          tip: tip,
        );
      }
    } catch (_) {
      // Tự động fallback về lộ trình mẫu khi offline.
    }
    return fallback;
  }

  MockInterviewGateway get _demoInterview =>
      _demo is MockInterviewGateway ? _demo as MockInterviewGateway : DemoAIRepository();

  Map<String, dynamic> _buildInterviewBaseBody(
    UserAnswer answer, {
    required AppLanguage language,
    required InterviewLevel level,
    required int round,
  }) {
    final q = answer.question;
    final resolveLang = language == AppLanguage.en ? AppLanguage.en : AppLanguage.vi;
    final selected = answer.selectedIndex >= 0 && answer.selectedIndex < q.options.length
        ? q.options[answer.selectedIndex].resolve(resolveLang)
        : '';
    return {
      'question': q.content.resolve(resolveLang, englishFirst: q.isEnglishSubject),
      'category': q.category,
      'correctAnswer': q.correctOption.resolve(resolveLang, englishFirst: q.isEnglishSubject),
      'selectedAnswer': selected,
      'userQuizOutcome': answer.isCorrect ? 'correct' : 'wrong',
      'language': language.code,
      'level': level.code,
      'round': round,
    };
  }

  @override
  Future<InterviewQuestionPrompt> askInterviewQuestion({
    required UserAnswer answer,
    required AppLanguage language,
    required InterviewLevel level,
    required int round,
    List<String> previousQuestions = const [],
  }) async {
    if (_isDemoMode()) {
      return _demoInterview.askInterviewQuestion(
        answer: answer,
        language: language,
        level: level,
        round: round,
        previousQuestions: previousQuestions,
      );
    }

    try {
      final json = await _api.post(
        mockInterviewPath,
        body: {
          ..._buildInterviewBaseBody(answer, language: language, level: level, round: round),
          'action': 'ask',
          'previousQuestions': previousQuestions,
        },
      );
      final parsed = InterviewQuestionPrompt.fromJson(json, fallbackRound: round);
      if (parsed.interviewQuestion.isNotEmpty) {
        return parsed.isDemo
            ? parsed.copyWith(notice: 'Máy chủ AI hiện đang ở Chế độ Demo.')
            : parsed;
      }
    } on AppException catch (e) {
      debugPrint('[AIRepository] askInterviewQuestion AppException: ${e.message}');
      if (fallbackToDemo && e.isConnectivityIssue) {
        final demo = await _demoInterview.askInterviewQuestion(
          answer: answer,
          language: language,
          level: level,
          round: round,
          previousQuestions: previousQuestions,
        );
        return demo.copyWith(notice: '${e.message}\n→ Đang dùng câu hỏi Demo.');
      }
      rethrow;
    } catch (e) {
      debugPrint('[AIRepository] askInterviewQuestion error: $e');
      if (!fallbackToDemo) rethrow;
    }
    final demo = await _demoInterview.askInterviewQuestion(
      answer: answer,
      language: language,
      level: level,
      round: round,
      previousQuestions: previousQuestions,
    );
    return demo.copyWith(notice: 'Không lấy được câu hỏi từ Gemini.\n→ Đang dùng câu hỏi Demo.');
  }

  @override
  Future<InterviewEvaluation> evaluateInterviewAnswer({
    required UserAnswer answer,
    required AppLanguage language,
    required InterviewLevel level,
    required int round,
    required String interviewQuestion,
    required String candidateAnswer,
  }) async {
    if (_isDemoMode()) {
      return _demoInterview.evaluateInterviewAnswer(
        answer: answer,
        language: language,
        level: level,
        round: round,
        interviewQuestion: interviewQuestion,
        candidateAnswer: candidateAnswer,
      );
    }

    try {
      final json = await _api.post(
        mockInterviewPath,
        body: {
          ..._buildInterviewBaseBody(answer, language: language, level: level, round: round),
          'action': 'evaluate',
          'interviewQuestion': interviewQuestion,
          'answer': candidateAnswer,
        },
      );
      final parsed = InterviewEvaluation.fromJson(json);
      return parsed.isDemo
          ? parsed.copyWith(notice: 'Máy chủ AI hiện đang ở Chế độ Demo.')
          : parsed;
    } on AppException catch (e) {
      debugPrint('[AIRepository] evaluateInterviewAnswer AppException: ${e.message}');
      if (fallbackToDemo && e.isConnectivityIssue) {
        final demo = await _demoInterview.evaluateInterviewAnswer(
          answer: answer,
          language: language,
          level: level,
          round: round,
          interviewQuestion: interviewQuestion,
          candidateAnswer: candidateAnswer,
        );
        return demo.copyWith(notice: '${e.message}\n→ Đang dùng đánh giá Demo.');
      }
      rethrow;
    } catch (e) {
      debugPrint('[AIRepository] evaluateInterviewAnswer error: $e');
      if (!fallbackToDemo) rethrow;
    }
    final demo = await _demoInterview.evaluateInterviewAnswer(
      answer: answer,
      language: language,
      level: level,
      round: round,
      interviewQuestion: interviewQuestion,
      candidateAnswer: candidateAnswer,
    );
    return demo.copyWith(notice: 'Không chấm được bài qua Gemini.\n→ Đang dùng đánh giá Demo.');
  }
}
