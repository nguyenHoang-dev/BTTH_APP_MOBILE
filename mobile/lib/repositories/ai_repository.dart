import 'package:flutter/foundation.dart';

import '../core/errors/app_exception.dart';
import '../models/ai_explanation.dart';
import '../models/localized_text.dart';
import '../models/question.dart';
import '../models/quiz_result.dart';
import '../screens/qr_question_screen.dart';
import '../services/api_client.dart';
import 'demo_ai_repository.dart';

/// Hợp đồng gọi AI giải thích câu hỏi.
abstract interface class AIRepository {
  Future<AIExplanation> explainAnswer(UserAnswer answer, {required AppLanguage language});
}

/// Bản triển khai chính:
///  - Demo Mode BẬT  -> trả mock data (không gọi mạng).
///  - Demo Mode TẮT  -> POST {baseUrl}/api/explain (timeout 15s qua ApiClient).
///  - Mất mạng/timeout & [fallbackToDemo] = true -> tự trả mock data kèm thông báo.
class AIRepositoryImpl implements AIRepository {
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

  /// Gửi văn bản trích xuất từ OCR lên Server AI để sinh bộ câu hỏi trắc nghiệm song ngữ.
  Future<({String source, List<Question> questions})> generateQuestionsFromOcr({
    required String ocrText,
    required String category,
    int count = 3,
  }) async {
    if (_isDemoMode()) {
      return (
        source: 'demo',
        questions: buildDemoOcrQuestions(ocrText: ocrText, category: category),
      );
    }

    try {
      final json = await _api.post(
        ocrQuestionsPath,
        body: {
          'ocrText': ocrText,
          'category': category,
          'count': count,
        },
      );
      final rawList = json['questions'];
      final source = (json['source'] ?? 'gemini').toString();
      if (rawList is List && rawList.isNotEmpty) {
        final parsed = <Question>[];
        for (final item in rawList) {
          if (item is Map) {
            parsed.add(
              QrQuestionCodec.decode(
                _encodeMap(Map<String, dynamic>.from(item)),
              ),
            );
          }
        }
        if (parsed.isNotEmpty) {
          return (source: source, questions: parsed);
        }
      }
    } catch (_) {
      // Tự động fallback sang bộ câu hỏi Demo nếu mất mạng hoặc server lỗi.
    }
    return (
      source: 'demo',
      questions: buildDemoOcrQuestions(ocrText: ocrText, category: category),
    );
  }

  static String _encodeMap(Map<String, dynamic> map) {
    final q = map['question'];
    final opts = map['options'];
    if (q is Map && opts is List) {
      return QrQuestionCodec.encode(
        Question(
          id: (map['id'] is int) ? map['id'] as int : 901,
          category: (map['category'] ?? 'Khối 1. Ngôn ngữ Dart').toString(),
          content: LocalizedText(
            vi: (q['vi'] ?? q['en'] ?? '').toString(),
            en: (q['en'] ?? q['vi'] ?? '').toString(),
          ),
          options: opts.map((e) {
            if (e is Map) {
              return LocalizedText(
                vi: (e['vi'] ?? e['en'] ?? '').toString(),
                en: (e['en'] ?? e['vi'] ?? '').toString(),
              );
            }
            return LocalizedText(vi: '$e', en: '$e');
          }).toList(growable: false),
          correctIndex: (map['correctIndex'] is int)
              ? map['correctIndex'] as int
              : 0,
          explanation: map['explanation'] is Map
              ? LocalizedText(
                  vi: (map['explanation']['vi'] ?? '').toString(),
                  en: (map['explanation']['en'] ?? '').toString(),
                )
              : null,
        ),
      );
    }
    return '';
  }

  static List<Question> buildDemoOcrQuestions({
    required String ocrText,
    required String category,
  }) {
    final snippet = ocrText.trim().isEmpty
        ? 'Flutter Widget & State'
        : ocrText.trim().split('\n').first;
    final shortSnippet =
        snippet.length > 55 ? '${snippet.substring(0, 55)}...' : snippet;

    return [
      Question(
        id: 901,
        category: category,
        content: LocalizedText(
          vi: 'Từ đoạn mã OCR "$shortSnippet", phương thức nào thông báo cho Flutter vẽ lại giao diện khi trạng thái thay đổi?',
          en: 'From the OCR snippet "$shortSnippet", which method notifies Flutter to rebuild the UI when state changes?',
        ),
        options: const [
          LocalizedText(
            vi: 'setState() / notifyListeners()',
            en: 'setState() / notifyListeners()',
          ),
          LocalizedText(
            vi: 'dispose() / deactivate()',
            en: 'dispose() / deactivate()',
          ),
          LocalizedText(
            vi: 'main() / runApp()',
            en: 'main() / runApp()',
          ),
          LocalizedText(
            vi: 'debugPrint()',
            en: 'debugPrint()',
          ),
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
    ];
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
}
