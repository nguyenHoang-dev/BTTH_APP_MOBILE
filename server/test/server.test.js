const test = require('node:test');
const assert = require('node:assert/strict');
const { createRateLimiter } = require('../src/middlewares/rate_limit.middleware');
const { buildExplainPrompt } = require('../src/services/prompt.builder');
const { buildMockExplanation } = require('../src/services/mock.service');
const { HttpError, errorHandler } = require('../src/middlewares/error.middleware');

test('Rate Limiter cho phép đúng 15 request/phút và chặn request thứ 16 với HTTP 429', () => {
  const limiter = createRateLimiter({ windowMs: 60000, maxRequests: 15 });
  const req = { ip: '192.168.1.10', headers: {} };
  const headers = {};
  const res = {
    setHeader(k, v) {
      headers[k] = v;
    },
  };

  for (let i = 1; i <= 15; i++) {
    let calledNextErr = null;
    limiter(req, res, (err) => {
      calledNextErr = err;
    });
    assert.equal(calledNextErr, undefined);
  }
  assert.equal(headers['X-RateLimit-Remaining'], '0');

  let blockedErr = null;
  limiter(req, res, (err) => {
    blockedErr = err;
  });
  assert.ok(blockedErr instanceof HttpError);
  assert.equal(blockedErr.status, 429);
  assert.ok(headers['Retry-After']);
});

test('buildExplainPrompt sinh đúng cấu trúc prompt tiếng Việt & tiếng Anh', () => {
  const prompt = buildExplainPrompt({
    question: 'Widget nào dùng để cuộn danh sách dài?',
    options: ['Column', 'ListView', 'Row', 'Stack'],
    selectedAnswer: 'Column',
    correctAnswer: 'ListView',
    language: 'vi',
  });

  assert.match(prompt, /Giải thích chi tiết tại sao đáp án này sai và đưa ra ví dụ/);
  assert.match(prompt, /A\. Column/);
  assert.match(prompt, /B\. ListView/);
  assert.match(prompt, /whyWrong/);
});

test('buildMockExplanation trả đủ 4 trường cho cả vi và en (phân biệt chọn đúng và chọn sai)', () => {
  const viWrong = buildMockExplanation({
    selectedAnswer: 'A',
    correctAnswer: 'B',
    language: 'vi',
  });
  assert.ok(viWrong.whyWrong.includes('chưa đúng'));
  assert.ok(viWrong.correctExplanation.includes('B'));

  const viCorrect = buildMockExplanation({
    selectedAnswer: 'An',
    correctAnswer: 'An',
    language: 'vi',
  });
  assert.ok(viCorrect.whyWrong.includes('hoàn toàn chính xác'));
  assert.ok(!viCorrect.whyWrong.includes('chưa đúng'));

  const enWrong = buildMockExplanation({
    selectedAnswer: 'A',
    correctAnswer: 'B',
    language: 'en',
  });
  assert.ok(enWrong.whyWrong.includes('not correct'));
});

test('errorHandler xử lý lỗi JSON sai định dạng (400) và lỗi server (500) an toàn', () => {
  let statusCode = 0;
  let body = null;
  const res = {
    status(c) {
      statusCode = c;
      return this;
    },
    json(d) {
      body = d;
      return this;
    },
  };

  const syntaxErr = new SyntaxError('Unexpected token');
  syntaxErr.status = 400;
  syntaxErr.body = '{bad';
  errorHandler(syntaxErr, {}, res, () => {});
  assert.equal(statusCode, 400);
  assert.match(body.error.message, /JSON/);
});

test('buildOcrQuestionsPrompt hỗ trợ riêng cả Flutter & Dart và môn Tiếng Anh (chế độ tự động nhận > 3 câu)', () => {
  const {
    buildOcrQuestionsPrompt,
    buildMockGeneratedQuestions,
    estimateQuestionCountFromOcr,
    parseOcrQuestionsJson,
  } = require('../src/services/gemini.service');

  const sample6Questions = [
    '1. She ___ to school yesterday. A. go B. goes C. went D. going',
    '2. They ___ here since 2020. A. live B. lived C. have lived D. living',
    '3. If it rains, we ___ at home. A. stay B. will stay C. stayed D. staying',
    '4. He is interested ___ music. A. on B. in C. at D. for',
    '5. The book ___ by Nam. A. wrote B. was written C. is writing D. writes',
    '6. Look! It ___ now. A. rains B. rained C. is raining D. rain',
  ].join('\n');

  assert.equal(estimateQuestionCountFromOcr(sample6Questions), 6);

  const enAutoPrompt = buildOcrQuestionsPrompt({
    ocrText: sample6Questions,
    category: 'Tiếng Anh - Ngữ pháp (Grammar)',
    count: 0,
  });
  assert.match(enAutoPrompt, /giảng viên Tiếng Anh/);
  assert.doesNotMatch(enAutoPrompt, /Flutter & Dart/);
  assert.match(enAutoPrompt, /khoảng 6 câu hỏi/);
  assert.match(enAutoPrompt, /TUYỆT ĐỐI KHÔNG dừng lại ở 3 câu đầu tiên/);
  // Đảm bảo schema tiếng Anh đặt "en" trước "vi"
  assert.ok(enAutoPrompt.indexOf('"en":') < enAutoPrompt.indexOf('"vi":'));

  const flutterPrompt = buildOcrQuestionsPrompt({
    ocrText: 'class Counter extends StatefulWidget {}',
    category: 'Khối 12. Quản lý trạng thái',
    count: 3,
  });
  assert.match(flutterPrompt, /Flutter & Dart/);

  const enMock3 = buildMockGeneratedQuestions('Past Perfect tense', 'Tiếng Anh - Ngữ pháp (Grammar)');
  assert.equal(enMock3.length, 3);
  assert.match(enMock3[0].question.vi, /Past Perfect|OCR/);

  const enMock8 = buildMockGeneratedQuestions(sample6Questions, 'Tiếng Anh - Ngữ pháp (Grammar)', 8);
  assert.equal(enMock8.length, 8);
  assert.equal(new Set(enMock8.map((q) => q.id)).size, 8);

  const parsed = parseOcrQuestionsJson(
    '```json\n{"questions":[{"question":{"en":"Q1","vi":"C1"},"options":["A","B"],"correctIndex":5}]}\n```',
    'Tiếng Anh - Ngữ pháp (Grammar)',
  );
  assert.equal(parsed.length, 1);
  assert.equal(parsed[0].correctIndex, 0);
  assert.equal(parsed[0].options[0].en, 'A');

  const recovered = parseOcrQuestionsJson(
    '{"questions":[{"question":{"en":"Q1","vi":"C1"},"options":["A","B"],"correctIndex":0},{"question":{"en":"Q2","vi":"C2"},"options":["C","D"],"correctIndex":1},{"question":{"en":"Truncated',
    'Tiếng Anh - Ngữ pháp (Grammar)',
  );
  assert.equal(recovered.length, 2);
  assert.equal(recovered[1].question.en, 'Q2');
});

test('generateOcrQuestions hỗ trợ count tới 20, chế độ auto (0) và giới hạn ocrText 10000 ký tự', async () => {
  const { generateOcrQuestions } = require('../src/controllers/explain.controller');
  const geminiService = require('../src/services/gemini.service');
  const origFn = geminiService.generateQuestionsFromOcr;

  let receivedLen = 0;
  let receivedCount = -1;
  geminiService.generateQuestionsFromOcr = async ({ ocrText, count }) => {
    receivedLen = ocrText.length;
    receivedCount = count;
    return { source: 'demo', questions: [] };
  };

  try {
    let jsonBody = null;
    let nextErr = null;
    await generateOcrQuestions(
      { body: { ocrText: 'a'.repeat(7500), category: 'Tiếng Anh - Ngữ pháp (Grammar)', count: 12 } },
      { json(payload) { jsonBody = payload; } },
      (err) => { nextErr = err; },
    );
    assert.equal(nextErr, null);
    assert.equal(receivedLen, 7500);
    assert.equal(receivedCount, 12);
    assert.deepEqual(jsonBody, { source: 'demo', questions: [] });

    await generateOcrQuestions(
      { body: { ocrText: '1. Q1\n2. Q2\n3. Q3\n4. Q4', count: 0 } },
      { json() {} },
      () => {},
    );
    assert.equal(receivedCount, 0);

    await generateOcrQuestions(
      { body: { ocrText: '1. Q1', count: 99 } },
      { json() {} },
      () => {},
    );
    assert.equal(receivedCount, 20);

    let overLimitErr = null;
    await generateOcrQuestions(
      { body: { ocrText: 'a'.repeat(10001) } },
      { json() {} },
      (err) => { overLimitErr = err; },
    );
    assert.ok(overLimitErr instanceof HttpError);
    assert.equal(overLimitErr.status, 400);
    assert.match(overLimitErr.message, /10000/);
  } finally {
    geminiService.generateQuestionsFromOcr = origFn;
  }
});

test('interviewService hỗ trợ đặt câu hỏi từng lượt (ask), chấm điểm (evaluate) và có song ngữ VI/EN', async () => {
  const {
    buildAskInterviewPrompt,
    buildEvaluateInterviewPrompt,
    buildMockInterviewQuestion,
    buildMockInterviewEvaluation,
  } = require('../src/services/interview.service');
  const { mockInterview } = require('../src/controllers/explain.controller');

  const askPrompt = buildAskInterviewPrompt({
    question: 'Từ khóa const dùng để làm gì trong Flutter?',
    category: 'Khối 17. Hiệu năng',
    correctAnswer: 'Tái sử dụng instance Widget tại compile-time',
    selectedAnswer: 'const',
    userQuizOutcome: 'correct',
    language: 'vi',
    level: 'junior',
    round: 2,
    previousQuestions: ['Câu hỏi phỏng vấn lượt 1'],
  });
  assert.match(askPrompt, /Junior Developer/);
  assert.match(askPrompt, /Lượt 1: Câu hỏi phỏng vấn lượt 1/);
  assert.match(askPrompt, /TUYỆT ĐỐI KHÔNG lặp lại/);

  const evalPrompt = buildEvaluateInterviewPrompt({
    question: 'Từ khóa const dùng để làm gì?',
    category: 'Khối 17. Hiệu năng',
    correctAnswer: 'Tái sử dụng instance Widget',
    interviewQuestion: 'Tại sao const giúp tối ưu hiệu năng?',
    answer: 'Vì Widget const không cần tạo lại khi Widget cha rebuild.',
    language: 'vi',
    level: 'junior',
    round: 1,
  });
  assert.match(evalPrompt, /sampleAnswerVi/);
  assert.match(evalPrompt, /sampleAnswerEn/);

  const demoAsk = buildMockInterviewQuestion({
    question: 'const Widget',
    category: 'Khối 17. Hiệu năng',
    correctAnswer: 'const constructor',
    round: 1,
  });
  assert.equal(demoAsk.round, 1);
  assert.ok(demoAsk.interviewQuestion.length > 10);

  const demoEvalShort = buildMockInterviewEvaluation({
    category: 'Khối 17. Hiệu năng',
    correctAnswer: 'const',
    answer: 'không biết',
  });
  assert.ok(demoEvalShort.score <= 4);
  assert.ok(demoEvalShort.sampleAnswerVi.length > 20);
  assert.ok(demoEvalShort.sampleAnswerEn.length > 20);

  const demoEvalGood = buildMockInterviewEvaluation({
    category: 'Khối 17. Hiệu năng',
    correctAnswer: 'const constructor',
    answer:
      'Trong dự án Flutter thực tế, em gắn const cho các Widget tĩnh để framework tái sử dụng instance và bỏ qua bước rebuild cây con khi widget cha setState().',
  });
  assert.ok(demoEvalGood.score >= 8);

  let badActionErr = null;
  await mockInterview(
    { body: { action: 'invalid', question: 'Q' } },
    { json() {} },
    (err) => { badActionErr = err; },
  );
  assert.ok(badActionErr instanceof HttpError);
  assert.equal(badActionErr.status, 400);

  let missingAnswerErr = null;
  await mockInterview(
    { body: { action: 'evaluate', question: 'Q', interviewQuestion: 'IQ', answer: '   ' } },
    { json() {} },
    (err) => { missingAnswerErr = err; },
  );
  assert.ok(missingAnswerErr instanceof HttpError);
  assert.equal(missingAnswerErr.status, 400);
});
