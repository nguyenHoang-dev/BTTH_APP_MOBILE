import 'package:flutter/foundation.dart';

import '../core/errors/app_exception.dart';
import '../core/state/view_state.dart';
import '../models/ai_explanation.dart';
import '../models/localized_text.dart';
import '../models/question.dart';
import '../models/quiz_result.dart';
import '../repositories/ai_repository.dart';
import '../repositories/demo_ai_repository.dart';

/// Trạng thái của AIExplanationDialog.
class AIProvider extends ChangeNotifier {
  AIProvider({required AIRepository aiRepository}) : _repo = aiRepository;

  final AIRepository _repo;

  MockInterviewGateway get interviewGateway {
    final repo = _repo;
    if (repo is MockInterviewGateway) return repo as MockInterviewGateway;
    return DemoAIRepository();
  }

  ViewState<AIExplanation> _state = const IdleState();
  ViewState<AIExplanation> get state => _state;

  /// Cache theo (questionId, selectedIndex, language) -> không gọi lại AI cho cùng 1 câu.
  final Map<String, AIExplanation> _cache = {};

  /// Chống race-condition: chỉ nhận kết quả của request mới nhất.
  int _requestId = 0;

  Future<void> explainAnswer(UserAnswer answer, AppLanguage language, {bool forceRefresh = false}) async {
    final key = '${answer.question.id}_${answer.selectedIndex}_${language.code}';
    final cached = _cache[key];
    if (!forceRefresh && cached != null) {
      _state = SuccessState(cached);
      notifyListeners();
      return;
    }

    final myId = ++_requestId;
    _state = const LoadingState();
    notifyListeners();

    ViewState<AIExplanation> next;
    try {
      final result = await _repo.explainAnswer(answer, language: language);
      final isBlank = result.whyWrong.trim().isEmpty && result.correctExplanation.trim().isEmpty;
      if (isBlank) {
        next = const EmptyState('AI chưa đưa ra được giải thích cho câu này.');
      } else {
        // Chỉ cache kết quả Gemini thật – tắt Demo Mode sẽ không bị trả về dữ liệu demo cũ.
        if (!result.isDemo) _cache[key] = result;
        next = SuccessState(result);
      }
    } on AppException catch (e) {
      next = ErrorState(e.message, error: e);
    } catch (e) {
      next = ErrorState('Không lấy được giải thích từ AI. Vui lòng thử lại.', error: e);
    }

    if (myId != _requestId) return; // Đã có request mới hơn.
    _state = next;
    notifyListeners();
  }

  void reset() {
    _requestId++;
    _state = const IdleState();
    notifyListeners();
  }

  /// Sinh câu hỏi trắc nghiệm song ngữ từ văn bản OCR (Mục 2.2 Kế hoạch 8.8).
  /// [count] = 0: tự động nhận toàn bộ câu có trong văn bản OCR.
  Future<({String source, List<Question> questions, String? notice})> generateQuestionsFromOcr({
    required String ocrText,
    required String category,
    int count = 0,
  }) async {
    final repo = _repo;
    if (repo is AIRepositoryImpl) {
      return repo.generateQuestionsFromOcr(
        ocrText: ocrText,
        category: category,
        count: count,
      );
    }
    return (
      source: 'demo',
      questions: AIRepositoryImpl.buildDemoOcrQuestions(
        ocrText: ocrText,
        category: category,
        count: count,
      ),
      notice: 'Đang dùng dữ liệu Demo cục bộ.',
    );
  }

  /// Phân tích thống kê 20 khối kiến thức và lập lộ trình học AI (Mục 2.3 Kế hoạch 8.8).
  Future<({String source, String summary, List<String> schedule, String tip})>
      generateStudyPlan(List<CategoryStat> stats) async {
    final repo = _repo;
    if (repo is AIRepositoryImpl) {
      return repo.generateStudyPlan(stats);
    }
    return (
      source: 'demo',
      summary: 'Hãy ưu tiên ôn tập các khối kiến thức có tỷ lệ đúng dưới 70%.',
      schedule: const [
        'Bước 1: Luyện tập từng khối yếu và đọc giải thích AI.',
        'Bước 2: Làm lại các câu trong Ngân hàng câu sai (Mistake Bank).',
        'Bước 3: Làm đề thi thử để kiểm tra lại.',
      ],
      tip: 'Đọc kỹ câu hỏi song ngữ để nắm chắc thuật ngữ chuyên ngành Flutter.',
    );
  }
}
