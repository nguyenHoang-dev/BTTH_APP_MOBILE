import 'package:flutter/foundation.dart';

import '../core/errors/app_exception.dart';
import '../models/localized_text.dart';
import '../models/mock_interview.dart';
import '../models/quiz_result.dart';
import '../repositories/ai_repository.dart';

/// Quản lý phiên luyện phỏng vấn thử từng câu hỏi (1 câu hỏi -> trả lời -> AI chấm -> tùy chọn tạo tiếp câu mới).
class MockInterviewProvider extends ChangeNotifier {
  MockInterviewProvider({
    required MockInterviewGateway gateway,
    required this.sourceAnswer,
    InterviewLevel initialLevel = InterviewLevel.junior,
  })  : _gateway = gateway, // ignore: prefer_initializing_formals
        _level = initialLevel;

  final MockInterviewGateway _gateway;
  final UserAnswer sourceAnswer;

  InterviewLevel _level;
  InterviewLevel get level => _level;

  final List<InterviewRoundItem> _rounds = [];
  List<InterviewRoundItem> get rounds => List.unmodifiable(_rounds);

  bool _isAskingQuestion = false;
  bool get isAskingQuestion => _isAskingQuestion;

  String? _loadError;
  String? get loadError => _loadError;

  int _requestToken = 0;

  InterviewRoundItem? get currentRound => _rounds.isEmpty ? null : _rounds.last;

  bool get isEvaluatingCurrent => currentRound?.isEvaluating ?? false;

  bool get canTypeAnswer {
    final cur = currentRound;
    return cur != null && !cur.isCompleted && !cur.isEvaluating && !_isAskingQuestion;
  }

  bool get canGenerateNext {
    final cur = currentRound;
    return cur != null && cur.isCompleted && !_isAskingQuestion;
  }

  void setLevel(InterviewLevel newLevel) {
    if (_level == newLevel) return;
    _level = newLevel;
    notifyListeners();
  }

  Future<void> start({required AppLanguage language}) async {
    if (_rounds.isNotEmpty || _isAskingQuestion) return;
    await generateNextQuestion(language: language);
  }

  Future<void> generateNextQuestion({required AppLanguage language}) async {
    if (_isAskingQuestion || isEvaluatingCurrent) return;

    final token = ++_requestToken;
    _isAskingQuestion = true;
    _loadError = null;
    notifyListeners();

    final nextRoundNumber = _rounds.length + 1;
    final previousQuestions = _rounds
        .map((r) => r.prompt.interviewQuestion)
        .toList(growable: false);

    try {
      final prompt = await _gateway.askInterviewQuestion(
        answer: sourceAnswer,
        language: language,
        level: _level,
        round: nextRoundNumber,
        previousQuestions: previousQuestions,
      );
      if (token != _requestToken) return;
      _rounds.add(InterviewRoundItem(round: nextRoundNumber, prompt: prompt));
    } on AppException catch (e) {
      if (token != _requestToken) return;
      _loadError = e.message;
    } catch (_) {
      if (token != _requestToken) return;
      _loadError = 'Không tạo được câu hỏi phỏng vấn. Vui lòng thử lại.';
    } finally {
      if (token == _requestToken) {
        _isAskingQuestion = false;
        notifyListeners();
      }
    }
  }

  Future<void> regenerateCurrentUnanswered({required AppLanguage language}) async {
    final cur = currentRound;
    if (cur == null || cur.isCompleted || cur.isEvaluating || _isAskingQuestion) return;

    final token = ++_requestToken;
    _isAskingQuestion = true;
    _loadError = null;
    notifyListeners();

    final previous = _rounds
        .map((r) => r.prompt.interviewQuestion)
        .toList(growable: false);

    try {
      final prompt = await _gateway.askInterviewQuestion(
        answer: sourceAnswer,
        language: language,
        level: _level,
        round: cur.round,
        previousQuestions: previous,
      );
      if (token != _requestToken) return;
      _rounds[_rounds.length - 1] = InterviewRoundItem(round: cur.round, prompt: prompt);
    } on AppException catch (e) {
      if (token != _requestToken) return;
      _loadError = e.message;
    } catch (_) {
      if (token != _requestToken) return;
      _loadError = 'Không đổi được câu hỏi phỏng vấn. Vui lòng thử lại.';
    } finally {
      if (token == _requestToken) {
        _isAskingQuestion = false;
        notifyListeners();
      }
    }
  }

  Future<void> submitAnswer(
    String rawAnswer, {
    required AppLanguage language,
  }) async {
    final text = rawAnswer.trim();
    final cur = currentRound;
    if (text.isEmpty || cur == null || cur.isCompleted || cur.isEvaluating || _isAskingQuestion) {
      return;
    }

    final token = ++_requestToken;
    final roundIndex = _rounds.length - 1;
    _rounds[roundIndex] = cur.copyWith(
      userAnswer: text,
      isEvaluating: true,
      clearError: true,
    );
    notifyListeners();

    try {
      final evaluation = await _gateway.evaluateInterviewAnswer(
        answer: sourceAnswer,
        language: language,
        level: _level,
        round: cur.round,
        interviewQuestion: cur.prompt.interviewQuestion,
        candidateAnswer: text,
      );
      if (token != _requestToken) return;
      _rounds[roundIndex] = _rounds[roundIndex].copyWith(
        evaluation: evaluation,
        isEvaluating: false,
      );
    } on AppException catch (e) {
      if (token != _requestToken) return;
      _rounds[roundIndex] = _rounds[roundIndex].copyWith(
        isEvaluating: false,
        errorMessage: e.message,
      );
    } catch (_) {
      if (token != _requestToken) return;
      _rounds[roundIndex] = _rounds[roundIndex].copyWith(
        isEvaluating: false,
        errorMessage: 'Không chấm được câu trả lời. Vui lòng thử lại.',
      );
    } finally {
      if (token == _requestToken) {
        notifyListeners();
      }
    }
  }
}
