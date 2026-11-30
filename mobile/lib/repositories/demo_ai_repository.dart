import '../models/ai_explanation.dart';
import '../models/localized_text.dart';
import '../models/mock_interview.dart';
import '../models/quiz_result.dart';
import 'ai_repository.dart';

/// Mock AI – chạy được 100% offline, không cần server hay API key.
/// Dùng cho: Demo Mode, fallback khi mất mạng, và trong test.
class DemoAIRepository implements AIRepository, MockInterviewGateway {
  DemoAIRepository({this.latency = const Duration(milliseconds: 800)});

  /// Giả lập độ trễ mạng để UI hiển thị trạng thái Loading.
  final Duration latency;

  @override
  Future<AIExplanation> explainAnswer(UserAnswer answer, {required AppLanguage language}) async {
    await Future<void>.delayed(latency);

    final isEn = language == AppLanguage.en;
    final lang = isEn ? AppLanguage.en : AppLanguage.vi;
    final q = answer.question;
    final correct = q.correctOption.resolve(lang);
    final hasSelection = answer.selectedIndex >= 0 && answer.selectedIndex < q.options.length;
    final selected = hasSelection ? q.options[answer.selectedIndex].resolve(lang) : '—';
    final isUserCorrect = answer.isCorrect;
    // Ưu tiên giải thích tĩnh có sẵn trong ngân hàng câu hỏi.
    final staticExplain = q.explanation?.resolve(lang);

    final String whyWrongText;
    if (isUserCorrect) {
      whyWrongText = isEn
          ? 'You selected "$selected" correctly! This option satisfies all the requirements of the question.'
          : 'Bạn đã chọn đúng "$selected"! Lựa chọn này hoàn toàn chính xác với ngữ cảnh và quy tắc của câu hỏi.';
    } else {
      whyWrongText = isEn
          ? '"$selected" is not correct for this question.'
          : '"$selected" chưa đúng với yêu cầu của câu hỏi.';
    }

    return AIExplanation(
      source: AISource.demo,
      whyWrong: whyWrongText,
      correctExplanation: staticExplain ??
          (isEn ? 'The correct answer is "$correct".' : 'Đáp án đúng là "$correct".'),
      example: isEn
          ? 'Example (demo): try applying "$correct" in a similar sentence.'
          : 'Ví dụ (demo): hãy thử áp dụng "$correct" vào một câu tương tự.',
      tip: isEn
          ? 'Tip: turn off Demo Mode and start the Node.js server for a real AI explanation.'
          : 'Mẹo: tắt Chế độ Demo và chạy server Node.js để nhận giải thích AI thật.',
    );
  }

  @override
  Future<InterviewQuestionPrompt> askInterviewQuestion({
    required UserAnswer answer,
    required AppLanguage language,
    required InterviewLevel level,
    required int round,
    List<String> previousQuestions = const [],
  }) async {
    await Future<void>.delayed(latency);

    final q = answer.question;
    final resolveLang = language == AppLanguage.en ? AppLanguage.en : AppLanguage.vi;
    final topic = q.correctOption.resolve(resolveLang, englishFirst: q.isEnglishSubject);

    if (q.isEnglishSubject) {
      final enPrompts = [
        'In a real workplace conversation or client meeting, how would you naturally use "$topic"? Share one example sentence.',
        'If a teammate makes a mistake related to "$topic" in a project report, how would you revise it clearly and politely?',
        'When answering a behavioral job interview question in English, why is accuracy around "$topic" important?',
      ];
      final viPrompts = [
        'Trong cuộc họp công việc hoặc email gửi khách hàng, bạn áp dụng "$topic" thế nào cho tự nhiên? Hãy thử đặt 1 câu ví dụ.',
        'Nếu đồng nghiệp viết nhầm cấu trúc liên quan tới "$topic" trong báo cáo, bạn sẽ sửa lại câu đó ra sao?',
        'Khi phỏng vấn xin việc bằng Tiếng Anh, lưu ý gì khi dùng "$topic" để diễn đạt chuyên nghiệp và đúng ngữ pháp?',
      ];
      final idx = (round - 1) % enPrompts.length;
      final qText = switch (language) {
        AppLanguage.en => enPrompts[idx],
        AppLanguage.vi => viPrompts[idx],
        AppLanguage.both => '${enPrompts[idx]}\n${viPrompts[idx]}',
      };
      return InterviewQuestionPrompt(
        round: round,
        interviewerGreeting: language == AppLanguage.en
            ? 'Round #$round (${level.label}): Let\'s practice real workplace English.'
            : 'Lượt #$round (${level.label}): Thử vận dụng vào giao tiếp công việc thực tế nhé.',
        interviewQuestion: qText,
        focusTopic: 'English Interview Practice',
        hintKeywords: [topic, 'Example sentence', 'Professional tone'],
        source: AISource.demo,
      );
    }

    final viScenarios = [
      answer.isCorrect
          ? 'Trong một dự án Flutter thực tế có nhiều màn hình cập nhật dữ liệu liên tục, bạn sẽ áp dụng "$topic" vào tình huống cụ thể nào và nó giúp tránh lỗi gì?'
          : 'Ở câu trắc nghiệm vừa rồi đáp án chuẩn là "$topic". Theo bạn, nếu xử lý sai phần này trong app Flutter thật thì giao diện hoặc hiệu năng sẽ gặp vấn đề gì?',
      'Giả sử màn hình đang triển khai "$topic" bị giật lag hoặc tốn bộ nhớ khi người dùng chuyển màn hình liên tục. Bạn sẽ kiểm tra và tối ưu theo thứ tự nào?',
      'Ở mức ${level.label}, bạn sẽ tổ chức tách lớp (architecture) hoặc viết test thế nào cho phần code liên quan tới "$topic"?',
    ];
    final enScenarios = [
      'In a production Flutter app with frequent UI updates, where would you apply "$topic" and what bug or bottleneck does it prevent?',
      'Suppose a screen involving "$topic" drops frames or leaks resources during fast navigation. Which checks and fixes would you apply first?',
      'At a ${level.label} level, how would you structure architecture layers and write tests for code involving "$topic"?',
    ];
    final idx = (round - 1) % viScenarios.length;
    final qText = switch (language) {
      AppLanguage.en => enScenarios[idx],
      AppLanguage.vi => viScenarios[idx],
      AppLanguage.both => '${viScenarios[idx]}\n${enScenarios[idx]}',
    };

    return InterviewQuestionPrompt(
      round: round,
      interviewerGreeting: language == AppLanguage.en
          ? 'Round #$round (${level.label}): I\'m your Flutter Tech Lead interviewer.'
          : 'Lượt #$round (${level.label}): Mình là Tech Lead phỏng vấn chủ đề "${q.category}".',
      interviewQuestion: qText,
      focusTopic: round == 1 ? 'Tình huống thực tế' : (round == 2 ? 'Debug & Hiệu năng' : 'Kiến trúc & Test'),
      hintKeywords: round == 1
          ? [topic, 'Vòng đời Widget', 'Tránh rebuild thừa']
          : ['Flutter DevTools', 'dispose()', 'Tách UI & Logic'],
      source: AISource.demo,
    );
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
    await Future<void>.delayed(latency);

    final q = answer.question;
    final resolveLang = language == AppLanguage.en ? AppLanguage.en : AppLanguage.vi;
    final topic = q.correctOption.resolve(resolveLang, englishFirst: q.isEnglishSubject);
    final trimmed = candidateAnswer.trim();
    final isUncertain = trimmed.length < 18 ||
        RegExp(r'^(không biết|chưa biết|chịu|ok|test|idk|none|ko biết|\?)$', caseSensitive: false)
            .hasMatch(trimmed);

    final score = isUncertain ? 3.5 : (trimmed.length >= 90 ? 8.5 : 7.0);
    final isEn = language == AppLanguage.en;

    return InterviewEvaluation(
      score: score,
      verdict: isEn
          ? (isUncertain
              ? 'Needs core concept review (Demo)'
              : (score >= 8 ? 'Strong practical answer (Demo)' : 'Good start — add concrete depth (Demo)'))
          : (isUncertain
              ? 'Cần ôn lại kiến thức trọng tâm (Demo)'
              : (score >= 8 ? 'Trả lời tốt, bám sát thực tế (Demo)' : 'Đúng hướng, nên bổ sung thêm ví dụ (Demo)')),
      strengths: [
        if (isUncertain)
          (isEn
              ? 'Attempted the prompt; compare with the model answer below.'
              : 'Đã thử trả lời để nhận biết phần kiến thức cần bổ sung.')
        else ...[
          isEn
              ? 'Focused directly on the interviewer\'s practical scenario.'
              : 'Đi thẳng vào tình huống thực tế mà nhà tuyển dụng đặt ra.',
          isEn
              ? 'Clear explanation flow suitable for a ${level.label} candidate.'
              : 'Mạch trình bày rõ ràng, phù hợp định hướng ${level.label}.',
        ],
      ],
      improvements: [
        isEn
            ? 'Tie "$topic" directly to a measurable effect (rebuild scope, memory safety, or maintainability).'
            : 'Liên kết rõ "$topic" với tác động thực tế (giảm rebuild, chống rò rỉ bộ nhớ hoặc dễ bảo trì).',
        isEn
            ? 'Give one short production example or edge case you handled.'
            : 'Thêm 1 ví dụ cụ thể hoặc tình huống ngoại lệ (edge case) để câu trả lời thuyết phục hơn.',
      ],
      sampleAnswerVi: q.isEnglishSubject
          ? 'Trong công việc thực tế, điểm quan trọng của phần này là "$topic". Em luôn kiểm tra lại thì, cấu trúc ngữ pháp và sắc thái lịch sự trước khi trao đổi với khách hàng hoặc trình bày trong buổi standup.'
          : 'Trong dự án Flutter thực tế, em ưu tiên dùng "$topic" để kiểm soát luồng dữ liệu rõ ràng và tránh rebuild thừa hay rò rỉ tài nguyên. Em cũng tách riêng phần xử lý khỏi Widget để dễ viết test và kiểm tra hiệu năng bằng Flutter DevTools.',
      sampleAnswerEn: q.isEnglishSubject
          ? 'In a real workplace situation, the core point here is "$topic". I pay close attention to grammar accuracy and polite phrasing so client communication and team standups remain clear.'
          : 'In production Flutter apps, I apply "$topic" to keep state predictable and prevent unnecessary widget rebuilds or memory leaks. I also decouple logic from the UI so it is straightforward to unit-test and profile with Flutter DevTools.',
      source: AISource.demo,
    );
  }
}
