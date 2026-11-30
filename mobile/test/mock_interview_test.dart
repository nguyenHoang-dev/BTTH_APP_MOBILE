import 'dart:convert';

import 'package:bilingual_quiz/models/ai_explanation.dart';
import 'package:bilingual_quiz/models/localized_text.dart';
import 'package:bilingual_quiz/models/mock_interview.dart';
import 'package:bilingual_quiz/models/quiz_result.dart';
import 'package:bilingual_quiz/providers/ai_provider.dart';
import 'package:bilingual_quiz/providers/mock_interview_provider.dart';
import 'package:bilingual_quiz/providers/practice_provider.dart';
import 'package:bilingual_quiz/providers/settings_provider.dart';
import 'package:bilingual_quiz/repositories/ai_repository.dart';
import 'package:bilingual_quiz/repositories/demo_ai_repository.dart';
import 'package:bilingual_quiz/screens/mock_interview_screen.dart';
import 'package:bilingual_quiz/screens/practice_screen.dart';
import 'package:bilingual_quiz/services/api_client.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'helpers/fakes.dart';

void main() {
  final sampleAnswer = UserAnswer(
    question: fakeQuestion(12, correct: 1, category: 'Khối 17. Hiệu năng'),
    selectedIndex: 1,
  );

  group('AI Mock Interviewer - Chat từng câu & chấm điểm', () {
    test('AIRepositoryImpl gọi /api/explain/mock-interview cho ask và evaluate', () async {
      final adapter = _MockInterviewAdapter();
      final client = ApiClient(
        baseUrl: 'http://interview.test',
        dio: Dio(BaseOptions(baseUrl: 'http://interview.test'))..httpClientAdapter = adapter,
      );
      final repo = AIRepositoryImpl(
        apiClient: client,
        isDemoMode: () => false,
      );

      final prompt1 = await repo.askInterviewQuestion(
        answer: sampleAnswer,
        language: AppLanguage.vi,
        level: InterviewLevel.junior,
        round: 1,
      );
      expect(adapter.requests.last['action'], 'ask');
      expect(adapter.requests.last['round'], 1);
      expect(prompt1.source, AISource.gemini);
      expect(prompt1.interviewQuestion, contains('#1'));

      final eval1 = await repo.evaluateInterviewAnswer(
        answer: sampleAnswer,
        language: AppLanguage.vi,
        level: InterviewLevel.junior,
        round: 1,
        interviewQuestion: prompt1.interviewQuestion,
        candidateAnswer: 'Em sẽ dùng const constructor để tránh rebuild thừa.',
      );
      expect(adapter.requests.last['action'], 'evaluate');
      expect(eval1.score, 8.5);
      expect(eval1.sampleAnswerVi, isNotEmpty);
      expect(eval1.sampleAnswerEn, isNotEmpty);
    });

    test('MockInterviewProvider chạy nhiều lượt: 1 câu -> trả lời & chấm -> gen câu tiếp theo', () async {
      final provider = MockInterviewProvider(
        gateway: DemoAIRepository(latency: Duration.zero),
        sourceAnswer: sampleAnswer,
      );

      await provider.start(language: AppLanguage.vi);
      expect(provider.rounds, hasLength(1));
      expect(provider.canTypeAnswer, isTrue);
      expect(provider.canGenerateNext, isFalse);

      await provider.submitAnswer(
        'Trong dự án Flutter, em dùng const constructor cho widget tĩnh để giảm rebuild cây con khi widget cha cập nhật.',
        language: AppLanguage.vi,
      );
      expect(provider.rounds[0].isCompleted, isTrue);
      expect(provider.rounds[0].evaluation!.score, greaterThanOrEqualTo(7.0));
      expect(provider.canGenerateNext, isTrue);

      await provider.generateNextQuestion(language: AppLanguage.vi);
      expect(provider.rounds, hasLength(2));
      expect(provider.rounds[1].round, 2);
      expect(provider.rounds[1].isCompleted, isFalse);
      expect(
        provider.rounds[1].prompt.interviewQuestion,
        isNot(equals(provider.rounds[0].prompt.interviewQuestion)),
      );
    });

    testWidgets('PracticeScreen hiển thị nút "Phỏng vấn sâu câu này" và mở MockInterviewScreen', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1080, 2200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final demoRepo = DemoAIRepository(latency: Duration.zero);
      final quizRepo = FakeQuizRepository(questions: [sampleAnswer.question]);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider(create: (_) => SettingsProvider(demoMode: true, language: AppLanguage.vi)),
            ChangeNotifierProvider(create: (_) => PracticeProvider(quizRepository: quizRepo)),
            ChangeNotifierProvider(create: (_) => AIProvider(aiRepository: demoRepo)),
          ],
          child: const MaterialApp(home: PracticeScreen()),
        ),
      );
      await tester.pumpAndSettle();

      // Trả lời câu trắc nghiệm
      await tester.tap(find.byKey(const Key('practice_option_1')));
      await tester.pumpAndSettle();

      final interviewBtn = find.byKey(const Key('mock_interview_button'));
      expect(interviewBtn, findsOneWidget);
      expect(find.text('Phỏng vấn sâu câu này'), findsOneWidget);

      await tester.ensureVisible(interviewBtn);
      await tester.tap(interviewBtn);
      await tester.pumpAndSettle();

      expect(find.byType(MockInterviewScreen), findsOneWidget);
      expect(find.byKey(const Key('interview_question_1')), findsOneWidget);

      // Gửi câu trả lời lượt 1 -> hiện điểm + mẫu Việt/Anh + nút Hỏi thêm 1 câu tiếp
      await tester.enterText(
        find.byKey(const Key('interview_answer_input')),
        'Em dùng B-vi trong Flutter để tối ưu hiệu năng rebuild và giữ code sạch.',
      );
      await tester.tap(find.byKey(const Key('send_interview_answer_button')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('interview_evaluation_1')), findsOneWidget);
      expect(find.textContaining('Tiếng Việt'), findsOneWidget);
      expect(find.textContaining('English'), findsOneWidget);

      final nextBtn = find.byKey(const Key('next_interview_question_button'));
      expect(nextBtn, findsOneWidget);
      await tester.tap(nextBtn);
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('interview_question_2')), findsOneWidget);
      expect(find.byKey(const Key('interview_answer_input')), findsOneWidget);
    });
  });
}

class _MockInterviewAdapter implements HttpClientAdapter {
  final List<Map<String, dynamic>> requests = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final data = Map<String, dynamic>.from(options.data as Map);
    requests.add(data);

    if (data['action'] == 'ask') {
      final round = data['round'] ?? 1;
      return ResponseBody.fromString(
        jsonEncode({
          'source': 'gemini',
          'round': round,
          'interviewerGreeting': 'Chào bạn, lượt #$round',
          'interviewQuestion': 'Câu hỏi phỏng vấn tình huống #$round',
          'focusTopic': 'Hiệu năng Widget',
          'hintKeywords': ['const', 'Element tree'],
        }),
        200,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );
    }

    return ResponseBody.fromString(
      jsonEncode({
        'source': 'gemini',
        'score': 8.5,
        'verdict': 'Rất tốt',
        'strengths': ['Nắm chắc cơ chế Flutter'],
        'improvements': ['Nêu thêm ví dụ DevTools'],
        'sampleAnswerVi': 'Mẫu trả lời Tiếng Việt chuẩn phỏng vấn.',
        'sampleAnswerEn': 'Model job-interview answer in English.',
      }),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}
