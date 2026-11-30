import 'ai_explanation.dart';

/// Cấp độ phỏng vấn để AI điều chỉnh độ xoáy của câu hỏi tình huống.
enum InterviewLevel {
  intern('intern', 'Intern / Fresher'),
  junior('junior', 'Junior'),
  mid('mid', 'Middle');

  const InterviewLevel(this.code, this.label);
  final String code;
  final String label;
}

/// 1 câu hỏi mở rộng do AI đóng vai nhà tuyển dụng đặt ra.
class InterviewQuestionPrompt {
  const InterviewQuestionPrompt({
    required this.round,
    required this.interviewerGreeting,
    required this.interviewQuestion,
    required this.focusTopic,
    required this.hintKeywords,
    required this.source,
    this.notice,
  });

  final int round;
  final String interviewerGreeting;
  final String interviewQuestion;
  final String focusTopic;
  final List<String> hintKeywords;
  final AISource source;
  final String? notice;

  bool get isDemo => source == AISource.demo;

  factory InterviewQuestionPrompt.fromJson(
    Map<String, dynamic> json, {
    int fallbackRound = 1,
  }) {
    final hints = json['hintKeywords'] is List
        ? (json['hintKeywords'] as List)
            .map((e) => '$e'.trim())
            .where((e) => e.isNotEmpty)
            .toList(growable: false)
        : const <String>[];
    final rawRound = json['round'];
    final round = rawRound is int && rawRound >= 1 ? rawRound : fallbackRound;
    return InterviewQuestionPrompt(
      round: round,
      interviewerGreeting: (json['interviewerGreeting'] ?? '').toString().trim(),
      interviewQuestion: (json['interviewQuestion'] ?? '').toString().trim(),
      focusTopic: (json['focusTopic'] ?? 'Flutter Interview').toString().trim(),
      hintKeywords: hints,
      source: json['source'] == 'gemini' ? AISource.gemini : AISource.demo,
    );
  }

  InterviewQuestionPrompt copyWith({String? notice}) => InterviewQuestionPrompt(
        round: round,
        interviewerGreeting: interviewerGreeting,
        interviewQuestion: interviewQuestion,
        focusTopic: focusTopic,
        hintKeywords: hintKeywords,
        source: source,
        notice: notice ?? this.notice,
      );
}

/// Kết quả AI chấm điểm cho 1 câu trả lời phỏng vấn kèm mẫu diễn đạt Việt - Anh.
class InterviewEvaluation {
  const InterviewEvaluation({
    required this.score,
    required this.verdict,
    required this.strengths,
    required this.improvements,
    required this.sampleAnswerVi,
    required this.sampleAnswerEn,
    required this.source,
    this.notice,
  });

  final double score;
  final String verdict;
  final List<String> strengths;
  final List<String> improvements;
  final String sampleAnswerVi;
  final String sampleAnswerEn;
  final AISource source;
  final String? notice;

  bool get isDemo => source == AISource.demo;

  factory InterviewEvaluation.fromJson(Map<String, dynamic> json) {
    final rawScore = json['score'];
    final parsedScore = rawScore is num ? rawScore.toDouble() : (double.tryParse('$rawScore') ?? 7.0);
    final score = parsedScore.clamp(0.0, 10.0).toDouble();

    List<String> parseList(dynamic raw) {
      if (raw is! List) return const [];
      return raw
          .map((e) => '$e'.trim())
          .where((e) => e.isNotEmpty)
          .toList(growable: false);
    }

    return InterviewEvaluation(
      score: score,
      verdict: (json['verdict'] ?? '').toString().trim(),
      strengths: parseList(json['strengths']),
      improvements: parseList(json['improvements']),
      sampleAnswerVi: (json['sampleAnswerVi'] ?? '').toString().trim(),
      sampleAnswerEn: (json['sampleAnswerEn'] ?? '').toString().trim(),
      source: json['source'] == 'gemini' ? AISource.gemini : AISource.demo,
    );
  }

  InterviewEvaluation copyWith({String? notice}) => InterviewEvaluation(
        score: score,
        verdict: verdict,
        strengths: strengths,
        improvements: improvements,
        sampleAnswerVi: sampleAnswerVi,
        sampleAnswerEn: sampleAnswerEn,
        source: source,
        notice: notice ?? this.notice,
      );
}

/// Một lượt phỏng vấn hoàn chỉnh: 1 câu hỏi -> 1 câu trả lời -> 1 kết quả chấm điểm AI.
class InterviewRoundItem {
  const InterviewRoundItem({
    required this.round,
    required this.prompt,
    this.userAnswer,
    this.evaluation,
    this.isEvaluating = false,
    this.errorMessage,
  });

  final int round;
  final InterviewQuestionPrompt prompt;
  final String? userAnswer;
  final InterviewEvaluation? evaluation;
  final bool isEvaluating;
  final String? errorMessage;

  bool get isCompleted => evaluation != null;

  InterviewRoundItem copyWith({
    InterviewQuestionPrompt? prompt,
    String? userAnswer,
    InterviewEvaluation? evaluation,
    bool? isEvaluating,
    String? errorMessage,
    bool clearError = false,
  }) {
    return InterviewRoundItem(
      round: round,
      prompt: prompt ?? this.prompt,
      userAnswer: userAnswer ?? this.userAnswer,
      evaluation: evaluation ?? this.evaluation,
      isEvaluating: isEvaluating ?? this.isEvaluating,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}
