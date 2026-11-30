import 'dart:convert';

import 'package:bilingual_quiz/models/localized_text.dart';
import 'package:bilingual_quiz/providers/ai_provider.dart';
import 'package:bilingual_quiz/providers/practice_provider.dart';
import 'package:bilingual_quiz/providers/quiz_provider.dart';
import 'package:bilingual_quiz/providers/settings_provider.dart';
import 'package:bilingual_quiz/repositories/ai_repository.dart';
import 'package:bilingual_quiz/screens/ocr_question_screen.dart';
import 'package:bilingual_quiz/services/api_client.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'helpers/fakes.dart';

void main() {
  group('OCR nhiều câu & Tài liệu Tiếng Anh (EN trước, VI dưới)', () {
    test('LocalizedText.resolve và Question.isEnglishSubject sắp xếp EN trước VI cho môn Tiếng Anh', () {
      const text = LocalizedText(vi: 'Bản dịch tiếng Việt', en: 'English text');
      expect(text.resolve(AppLanguage.both), 'Bản dịch tiếng Việt\nEnglish text');
      expect(
        text.resolve(AppLanguage.both, englishFirst: true),
        'English text\nBản dịch tiếng Việt',
      );

      final enQuestion = fakeQuestion(1, category: 'Tiếng Anh - Ngữ pháp (Grammar)');
      final flutterQuestion = fakeQuestion(2, category: 'Khối 12. Quản lý trạng thái');
      expect(enQuestion.isEnglishSubject, isTrue);
      expect(flutterQuestion.isEnglishSubject, isFalse);
    });

    test('AIRepositoryImpl.estimateQuestionCountFromOcr đếm được nhiều hơn 3 câu đánh số', () {
      const sample = '''
1. She ___ to school yesterday.
2. They ___ here since 2020.
3. If it rains, we ___ at home.
4. He is interested ___ music.
5. This house ___ in 1999.
6. Listen! Someone ___ at the door.
''';
      expect(AIRepositoryImpl.estimateQuestionCountFromOcr(sample), 6);
    });

    test('AIRepositoryImpl.generateQuestionsFromOcr nhận đủ >3 câu từ server và gửi count=0 mặc định', () async {
      final adapter = _MockOcrServerAdapter(returnedCount: 6);
      final client = ApiClient(
        baseUrl: 'http://ocr.test',
        dio: Dio(BaseOptions(baseUrl: 'http://ocr.test'))..httpClientAdapter = adapter,
      );
      final repo = AIRepositoryImpl(
        apiClient: client,
        isDemoMode: () => false,
      );

      final result = await repo.generateQuestionsFromOcr(
        ocrText: '1. Q1\n2. Q2\n3. Q3\n4. Q4\n5. Q5\n6. Q6',
        category: 'Tiếng Anh - Ngữ pháp (Grammar)',
      );

      expect(adapter.lastRequestBody?['count'], 0);
      expect(result.source, 'gemini');
      expect(result.questions, hasLength(6));
      expect(result.questions.first.isEnglishSubject, isTrue);
      expect(result.questions.map((q) => q.id).toSet(), hasLength(6));
    });

    testWidgets('OcrQuestionScreen nhận >3 câu Tiếng Anh và hiển thị tiếng Anh lên trước tiếng Việt', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1080, 2200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final adapter = _MockOcrServerAdapter(returnedCount: 5);
      final client = ApiClient(
        baseUrl: 'http://ocr.test',
        dio: Dio(BaseOptions(baseUrl: 'http://ocr.test'))..httpClientAdapter = adapter,
      );
      final aiRepo = AIRepositoryImpl(apiClient: client, isDemoMode: () => false);
      final quizRepo = FakeQuizRepository();

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider(create: (_) => SettingsProvider(demoMode: false)),
            ChangeNotifierProvider(create: (_) => AIProvider(aiRepository: aiRepo)),
            ChangeNotifierProvider(
              create: (_) => QuizProvider(
                quizRepository: quizRepo,
                historyRepository: FakeHistoryRepository(),
              ),
            ),
            ChangeNotifierProvider(
              create: (_) => PracticeProvider(quizRepository: quizRepo),
            ),
          ],
          child: const MaterialApp(home: OcrQuestionScreen()),
        ),
      );
      await tester.pumpAndSettle();

      // Nạp đề Tiếng Anh mẫu (5 câu)
      await tester.tap(find.byKey(const Key('demo_ocr_english_sample_button')));
      await tester.pumpAndSettle();

      expect(find.textContaining('Phát hiện khoảng 5 câu hỏi'), findsOneWidget);

      // Bấm tạo câu hỏi (mặc định Tự động -> count = 0)
      final genBtn = find.byKey(const Key('generate_ocr_questions_button'));
      await tester.ensureVisible(genBtn);
      await tester.tap(genBtn);
      await tester.pumpAndSettle();

      expect(adapter.lastRequestBody?['count'], 0);
      expect(find.textContaining('Kết quả AI (5 câu'), findsOneWidget);

      // Kiểm tra Tiếng Anh nằm phía trên Tiếng Việt ở câu hỏi, đáp án & giải thích
      final enQuestionTop = tester.getTopLeft(find.text('English question #1')).dy;
      final viQuestionTop = tester.getTopLeft(find.text('Câu hỏi tiếng Việt #1')).dy;
      expect(enQuestionTop, lessThan(viQuestionTop));

      expect(
        find.text('A. English opt A1\nNghĩa tiếng Việt A1'),
        findsOneWidget,
      );
      expect(
        find.text('💡 English explanation #1\nGiải thích tiếng Việt #1'),
        findsOneWidget,
      );

      // Cuộn xuống để xác nhận đủ tới Câu 5 trong ListView
      await tester.scrollUntilVisible(
        find.text('Câu 5'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Câu 5'), findsOneWidget);
      expect(find.text('English question #5'), findsOneWidget);
    });

    testWidgets('OcrQuestionScreen cảnh báo và chặn tạo khi chọn vượt quá số câu quét được trong đề', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1080, 2200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final adapter = _MockOcrServerAdapter(returnedCount: 5);
      final client = ApiClient(
        baseUrl: 'http://ocr.test',
        dio: Dio(BaseOptions(baseUrl: 'http://ocr.test'))..httpClientAdapter = adapter,
      );
      final aiRepo = AIRepositoryImpl(apiClient: client, isDemoMode: () => false);
      final quizRepo = FakeQuizRepository();

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider(create: (_) => SettingsProvider(demoMode: false)),
            ChangeNotifierProvider(create: (_) => AIProvider(aiRepository: aiRepo)),
            ChangeNotifierProvider(
              create: (_) => QuizProvider(
                quizRepository: quizRepo,
                historyRepository: FakeHistoryRepository(),
              ),
            ),
            ChangeNotifierProvider(
              create: (_) => PracticeProvider(quizRepository: quizRepo),
            ),
          ],
          child: const MaterialApp(home: OcrQuestionScreen()),
        ),
      );
      await tester.pumpAndSettle();

      // Nạp đề mẫu 5 câu
      await tester.tap(find.byKey(const Key('demo_ocr_english_sample_button')));
      await tester.pumpAndSettle();

      // Chọn 8 câu (> 5 câu trong đề) -> hiện cảnh báo & khóa nút tạo
      await tester.tap(find.byKey(const Key('ocr_count_chip_8')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('ocr_count_exceeded_warning')), findsOneWidget);
      expect(find.textContaining('Vượt mức 5 câu trong đề'), findsOneWidget);

      final disabledBtn = tester.widget<FilledButton>(
        find.byKey(const Key('generate_ocr_questions_button')),
      );
      expect(disabledBtn.onPressed, isNull);
      expect(adapter.lastRequestBody, isNull);

      // Chọn lại 5 câu (<= 5) -> hết cảnh báo & mở khóa nút tạo
      await tester.tap(find.byKey(const Key('ocr_count_chip_5')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('ocr_count_exceeded_warning')), findsNothing);
      final enabledBtn = tester.widget<FilledButton>(
        find.byKey(const Key('generate_ocr_questions_button')),
      );
      expect(enabledBtn.onPressed, isNotNull);
    });
  });
}

class _MockOcrServerAdapter implements HttpClientAdapter {
  _MockOcrServerAdapter({required this.returnedCount});

  final int returnedCount;
  Map<String, dynamic>? lastRequestBody;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final data = options.data;
    if (data is Map) {
      lastRequestBody = Map<String, dynamic>.from(data);
    }

    final questions = [
      for (var i = 1; i <= returnedCount; i++)
        {
          'category': lastRequestBody?['category'] ?? 'Tiếng Anh - Ngữ pháp (Grammar)',
          'question': {
            'en': 'English question #$i',
            'vi': 'Câu hỏi tiếng Việt #$i',
          },
          'options': [
            {'en': 'English opt A$i', 'vi': 'Nghĩa tiếng Việt A$i'},
            {'en': 'English opt B$i', 'vi': 'Nghĩa tiếng Việt B$i'},
            {'en': 'English opt C$i', 'vi': 'Nghĩa tiếng Việt C$i'},
            {'en': 'English opt D$i', 'vi': 'Nghĩa tiếng Việt D$i'},
          ],
          'correctIndex': 0,
          'explanation': {
            'en': 'English explanation #$i',
            'vi': 'Giải thích tiếng Việt #$i',
          },
        },
    ];

    return ResponseBody.fromString(
      jsonEncode({'source': 'gemini', 'questions': questions}),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}
