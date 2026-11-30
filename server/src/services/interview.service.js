const env = require('../config/env');
const geminiService = require('./gemini.service');

const VALID_LEVELS = new Set(['intern', 'junior', 'mid']);

function normalizeLevel(level) {
  const safe = typeof level === 'string' ? level.trim().toLowerCase() : '';
  return VALID_LEVELS.has(safe) ? safe : 'junior';
}

function normalizeLanguage(language) {
  if (language === 'en' || language === 'both') return language;
  return 'vi';
}

function parseJsonObject(raw) {
  const cleaned = String(raw || '').replace(/```json|```/gi, '').trim();
  try {
    return JSON.parse(cleaned);
  } catch {
    const start = cleaned.indexOf('{');
    const end = cleaned.lastIndexOf('}');
    if (start !== -1 && end > start) {
      return JSON.parse(cleaned.slice(start, end + 1));
    }
    throw new Error('Không phân tích được JSON phỏng vấn từ AI.');
  }
}

function _levelLabel(level) {
  return switchLevel(level, {
    intern: 'Intern / Fresher',
    junior: 'Junior Developer',
    mid: 'Middle Developer',
  });
}

function switchLevel(level, map) {
  return map[normalizeLevel(level)] ?? map.junior;
}

function _languageInstruction(language, isEnglish) {
  if (language === 'en') {
    return 'Write all interviewer messages, questions, feedback, strengths, and improvements in natural professional English.';
  }
  if (language === 'both') {
    return isEnglish
      ? 'Trình bày câu hỏi và nhận xét song ngữ: viết Tiếng Anh trước, xuống dòng kèm bản Tiếng Việt ở dưới (giữ nguyên thuật ngữ chuyên môn).'
      : 'Trình bày câu hỏi và nhận xét song ngữ: viết Tiếng Việt trước, xuống dòng kèm bản Tiếng Anh ngắn gọn ở dưới.';
  }
  return 'Viết toàn bộ lời chào, câu hỏi phỏng vấn và nhận xét bằng Tiếng Việt tự nhiên, giữ nguyên các từ khóa/thuật ngữ kỹ thuật Flutter, Dart hoặc Tiếng Anh chuyên ngành.';
}

function buildAskInterviewPrompt({
  question,
  category = '',
  correctAnswer = '',
  selectedAnswer = '',
  userQuizOutcome = 'correct',
  language = 'vi',
  level = 'junior',
  round = 1,
  previousQuestions = [],
}) {
  const isEnglish = geminiService.isEnglishCategory(category);
  const safeLevel = normalizeLevel(level);
  const safeLang = normalizeLanguage(language);
  const safeRound = Number.isInteger(round) && round >= 1 ? round : 1;

  const role = isEnglish
    ? `nhà tuyển dụng / chuyên gia phỏng vấn Tiếng Anh ứng dụng trong môi trường công việc (${_levelLabel(safeLevel)})`
    : `Tech Lead / Senior Flutter Engineer đang phỏng vấn ứng viên vị trí ${_levelLabel(safeLevel)}`;

  const roundAngle = safeRound === 1
    ? (userQuizOutcome === 'wrong'
        ? 'Ứng viên vừa chọn SAI câu trắc nghiệm nền tảng này. Hãy đặt 1 câu hỏi phỏng vấn tình huống thực tế nhẹ nhàng giúp họ giải thích lại bản chất vấn đề và cách áp dụng đúng trong dự án.'
        : 'Ứng viên vừa trả lời ĐÚNG câu trắc nghiệm này. Hãy đóng vai nhà tuyển dụng đặt 1 câu hỏi tình huống thực tế xoay quanh ứng dụng của kiến thức này trong dự án thật (không hỏi lại y hệt lý thuyết trắc nghiệm).')
    : `Đây là câu hỏi đào sâu lượt #${safeRound}. Hãy đặt 1 câu hỏi thực tế KHÁC hẳn các câu đã hỏi trước đó, xoáy sâu hơn vào edge-case, debug lỗi thực tế, hiệu năng hoặc trade-off kiến trúc.`;

  const prevBlock = Array.isArray(previousQuestions) && previousQuestions.length > 0
    ? `\nCác câu hỏi phỏng vấn đã hỏi ở các lượt trước (TUYỆT ĐỐI KHÔNG lặp lại):\n${previousQuestions
        .slice(-6)
        .map((q, idx) => `- Lượt ${idx + 1}: ${q}`)
        .join('\n')}`
    : '';

  return `Bạn là ${role}.
Ngữ cảnh câu hỏi trắc nghiệm ứng viên vừa làm xong:
- Chủ đề: ${category || 'Flutter & Dart'}
- Câu hỏi gốc: ${question}
- Đáp án đúng: ${correctAnswer || '(không có)'}
- Đáp án ứng viên vừa chọn: ${selectedAnswer || '(không có)'} (${userQuizOutcome === 'wrong' ? 'Chưa đúng' : 'Chính xác'})
${prevBlock}

Nhiệm vụ lượt #${safeRound}:
${roundAngle}
- Chỉ đặt DUY NHẤT 1 câu hỏi phỏng vấn súc tích, rõ ràng để ứng viên trả lời trong khoảng 3–6 câu.
- ${_languageInstruction(safeLang, isEnglish)}

Trả về DUY NHẤT một JSON object hợp lệ (không kèm markdown):
{
  "interviewerGreeting": "1 câu dẫn tự nhiên của nhà tuyển dụng...",
  "interviewQuestion": "1 câu hỏi phỏng vấn thực tế duy nhất...",
  "focusTopic": "Tên ngắn chủ đề đang kiểm tra (2-5 từ)",
  "hintKeywords": ["từ khóa gợi ý 1", "từ khóa gợi ý 2", "từ khóa gợi ý 3"]
}`;
}

function buildEvaluateInterviewPrompt({
  question,
  category = '',
  correctAnswer = '',
  interviewQuestion,
  answer,
  language = 'vi',
  level = 'junior',
  round = 1,
}) {
  const isEnglish = geminiService.isEnglishCategory(category);
  const safeLevel = normalizeLevel(level);
  const safeLang = normalizeLanguage(language);

  const role = isEnglish
    ? `giám khảo phỏng vấn Tiếng Anh (${_levelLabel(safeLevel)})`
    : `Senior Flutter Tech Lead đang chấm câu trả lời phỏng vấn ứng viên vị trí ${_levelLabel(safeLevel)}`;

  return `Bạn là ${role}.
Ngữ cảnh bài học gốc:
- Chủ đề: ${category || 'Flutter & Dart'}
- Câu trắc nghiệm gốc: ${question}
- Đáp án chuẩn: ${correctAnswer || '(không có)'}

Lượt phỏng vấn #${round}:
- Câu hỏi bạn đã đặt cho ứng viên: "${interviewQuestion}"
- Câu trả lời của ứng viên: "${answer}"

Yêu cầu chấm điểm & góp ý:
1. Chấm điểm công tâm trên thang 0 đến 10 (cho phép .5, vd: 7.5):
   - Nếu ứng viên trả lời qua loa ("không biết", "ok", "test", quá ngắn hoặc sai trọng tâm), chấm điểm thấp (0–3.5), chỉ rõ điểm còn thiếu một cách khích lệ.
   - Nếu trả lời đúng hướng nhưng thiếu chiều sâu thực tế hoặc từ khóa quan trọng, chấm 5–7.5.
   - Nếu trả lời mạch lạc, có ví dụ/cơ chế/trade-off chuẩn thực tế dự án, chấm 8–10.
2. Cho verdict ngắn gọn, 1–3 điểm mạnh (strengths), 1–3 điểm cần bổ sung (improvements).
3. Ngôn ngữ cho verdict / strengths / improvements: ${_languageInstruction(safeLang, isEnglish)}
4. BẮT BUỘC phải có CẢ HAI mẫu diễn đạt chuẩn khi đi phỏng vấn xin việc (tự nhiên, chuyên nghiệp, dài 3–5 câu):
   - "sampleAnswerVi": Cách trả lời chuẩn bằng Tiếng Việt.
   - "sampleAnswerEn": Cách trả lời chuẩn bằng Tiếng Anh.

Trả về DUY NHẤT một JSON object hợp lệ (không kèm markdown):
{
  "score": 7.5,
  "verdict": "Nhận xét xếp loại ngắn...",
  "strengths": ["Điểm làm tốt 1...", "Điểm làm tốt 2..."],
  "improvements": ["Điểm cần bổ sung 1...", "Điểm cần bổ sung 2..."],
  "sampleAnswerVi": "Câu trả lời mẫu chuẩn phỏng vấn bằng Tiếng Việt...",
  "sampleAnswerEn": "Model job-interview answer in natural English..."
}`;
}

function buildMockInterviewQuestion({
  question,
  category = '',
  correctAnswer = '',
  userQuizOutcome = 'correct',
  language = 'vi',
  level = 'junior',
  round = 1,
}) {
  const isEnglish = geminiService.isEnglishCategory(category);
  const safeLang = normalizeLanguage(language);
  const safeRound = Number.isInteger(round) && round >= 1 ? round : 1;
  const topicSnippet = String(correctAnswer || question || 'Flutter').trim().slice(0, 80);

  if (isEnglish) {
    const enQuestions = [
      `In a real workplace conversation or project standup, how would you apply "${topicSnippet}" naturally? Give one example sentence.`,
      `If a teammate writes an unclear or grammatically incorrect version of "${topicSnippet}" in an email to a client, how would you politely rephrase it?`,
      `How do you choose between formal and casual phrasing around "${topicSnippet}" during a job interview in English?`,
    ];
    const viQuestions = [
      `Trong tình huống trao đổi công việc thật hoặc họp daily standup, bạn sẽ áp dụng "${topicSnippet}" như thế nào? Hãy đặt 1 câu ví dụ hoàn chỉnh.`,
      `Nếu đồng nghiệp viết sai cấu trúc liên quan tới "${topicSnippet}" trong email gửi khách hàng, bạn sẽ sửa lại thế nào cho tự nhiên và lịch sự?`,
      `Khi trả lời phỏng vấn xin việc bằng Tiếng Anh, bạn lưu ý gì để diễn đạt ý liên quan tới "${topicSnippet}" chuẩn ngữ pháp và chuyên nghiệp?`,
    ];
    const idx = (safeRound - 1) % enQuestions.length;
    const greetingEn = `Round #${safeRound}: Let's practice applying this in a real interview context.`;
    const greetingVi = `Lượt #${safeRound}: Hãy thử áp dụng kiến thức này vào tình huống giao tiếp phỏng vấn thực tế.`;
    const qEn = enQuestions[idx];
    const qVi = viQuestions[idx];

    return {
      source: 'demo',
      round: safeRound,
      interviewerGreeting:
        safeLang === 'en' ? greetingEn : safeLang === 'both' ? `${greetingEn}\n${greetingVi}` : greetingVi,
      interviewQuestion:
        safeLang === 'en' ? qEn : safeLang === 'both' ? `${qEn}\n${qVi}` : qVi,
      focusTopic: safeLang === 'en' ? 'Practical English Usage' : 'Tiếng Anh phỏng vấn thực tế',
      hintKeywords: ['Context', 'Example sentence', 'Polite phrasing'],
    };
  }

  const flutterScenariosVi = [
    userQuizOutcome === 'wrong'
      ? `Ở câu trắc nghiệm vừa rồi có đáp án chuẩn là "${topicSnippet}". Trong một màn hình Flutter thực tế, bạn có thể giải thích lại vì sao giải pháp này đúng và nó giúp tránh lỗi gì khi chạy app?`
      : `Trong một ứng dụng Flutter thực tế có nhiều màn hình và dữ liệu cập nhật liên tục, bạn sẽ áp dụng "${topicSnippet}" vào tình huống nào để code sạch và ổn định hơn?`,
    `Giả sử màn hình đang dùng "${topicSnippet}" bị giật lag (frame drop) hoặc rò rỉ bộ nhớ khi người dùng chuyển tab nhanh qua lại. Bạn sẽ kiểm tra và xử lý những điểm nào trước tiên?`,
    `Khi làm việc nhóm theo Clean Architecture với cấp độ ${_levelLabel(level)}, bạn tổ chức unit test hoặc tách layer thế nào khi có logic liên quan tới "${topicSnippet}"?`,
  ];
  const flutterScenariosEn = [
    `In a production Flutter app with frequent state updates, where would you apply "${topicSnippet}", and what concrete bug or pitfall does it prevent?`,
    `Suppose a screen using "${topicSnippet}" starts dropping frames or leaking resources during fast navigation. Which bottlenecks would you inspect first and how would you fix them?`,
    `At a ${_levelLabel(level)} level, how would you structure layers and write unit/widget tests around "${topicSnippet}" in a team codebase?`,
  ];

  const idx = (safeRound - 1) % flutterScenariosVi.length;
  const greetingVi = `Chào bạn (lượt #${safeRound} • ${_levelLabel(level)}). Mình là Tech Lead đang phỏng vấn về chủ đề "${category || 'Flutter & Dart'}".`;
  const greetingEn = `Round #${safeRound} (${_levelLabel(level)}): I am your Flutter Tech Lead interviewer for "${category || 'Flutter & Dart'}".`;

  return {
    source: 'demo',
    round: safeRound,
    interviewerGreeting:
      safeLang === 'en' ? greetingEn : safeLang === 'both' ? `${greetingVi}\n${greetingEn}` : greetingVi,
    interviewQuestion:
      safeLang === 'en'
        ? flutterScenariosEn[idx]
        : safeLang === 'both'
          ? `${flutterScenariosVi[idx]}\n${flutterScenariosEn[idx]}`
          : flutterScenariosVi[idx],
    focusTopic: safeRound === 1 ? 'Tình huống dự án' : safeRound === 2 ? 'Debug & Hiệu năng' : 'Kiến trúc & Testing',
    hintKeywords:
      safeRound === 1
        ? [topicSnippet.slice(0, 28), 'Vòng đời Widget', 'Tránh rebuild thừa']
        : ['DevTools / Profile', 'dispose()', 'Tách logic & UI'],
  };
}

function buildMockInterviewEvaluation({
  category = '',
  correctAnswer = '',
  answer = '',
  language = 'vi',
}) {
  const isEnglish = geminiService.isEnglishCategory(category);
  const safeLang = normalizeLanguage(language);
  const trimmed = String(answer || '').trim();
  const isUncertain =
    trimmed.length < 18 ||
    /^(không biết|chưa biết|chịu|ok|test|idk|none|ko biết|\?)$/i.test(trimmed);

  const score = isUncertain ? 3.5 : trimmed.length >= 90 ? 8.5 : 7.0;
  const topicRef = String(correctAnswer || category || 'Flutter & Dart').trim();

  const verdict = safeLang === 'en'
    ? (isUncertain ? 'Needs core review (Demo)' : score >= 8 ? 'Strong practical answer (Demo)' : 'Good direction, add depth (Demo)')
    : (isUncertain ? 'Cần củng cố thêm ý chính (Demo)' : score >= 8 ? 'Trả lời tốt, sát thực tế (Demo)' : 'Đúng hướng, nên bổ sung ví dụ cụ thể (Demo)');

  const strengths = isUncertain
    ? [safeLang === 'en' ? 'Completed the attempt; review the model answer below.' : 'Đã tham gia trả lời thử để nhận ra điểm còn hổng.']
    : [
        safeLang === 'en'
          ? 'Addressed the core scenario directly.'
          : 'Đi thẳng vào trọng tâm câu hỏi tình huống.',
        safeLang === 'en'
          ? 'Clear explanation structure for an interview.'
          : 'Cách diễn đạt rõ ràng, có ý thực tế.',
      ];

  const improvements = [
    safeLang === 'en'
      ? `Explicitly connect your answer to "${topicRef}" and mention one real project impact (performance, readability, or bug prevention).`
      : `Nên nhắc rõ vai trò của "${topicRef}" kèm 1 ví dụ cụ thể về hiệu năng, vòng đời hoặc cách tránh lỗi khi chạy thực tế.`,
    safeLang === 'en'
      ? 'Mention edge cases (e.g., disposal, error handling, or rebuild scope) to stand out.'
      : 'Bổ sung thêm tình huống ngoại lệ (edge-case như giải phóng tài nguyên, xử lý lỗi hoặc giới hạn phạm vi rebuild) để ghi điểm cao hơn.',
  ];

  const sampleAnswerVi = isEnglish
    ? `Trong ngữ cảnh công việc thực tế, điểm cốt lõi của câu này nằm ở "${topicRef}". Em thường kiểm tra thì/cấu trúc và sắc thái lịch sự trước khi gửi cho khách hàng hoặc đồng nghiệp; ví dụ em sẽ viết một câu hoàn chỉnh đúng ngữ pháp thay vì dịch từng chữ từ tiếng Việt.`
    : `Trong dự án Flutter thực tế, em ưu tiên áp dụng "${topicRef}" vì nó giúp kiểm soát rõ luồng dữ liệu và hạn chế các lỗi ngoài ý muốn như rebuild thừa hoặc rò rỉ tài nguyên. Khi cần kiểm chứng, em thường tách phần xử lý khỏi Widget để viết unit test và kiểm tra lại bằng Flutter DevTools.`;

  const sampleAnswerEn = isEnglish
    ? `In a real workplace scenario, the key point here is "${topicRef}". I focus on accuracy, tense consistency, and natural tone so client emails and standup updates stay clear and professional.`
    : `In a production Flutter project, I apply "${topicRef}" to keep state flow predictable and avoid unnecessary widget rebuilds or resource leaks. I also separate business logic from the UI layer so it can be unit-tested and profiled easily with Flutter DevTools.`;

  return {
    source: 'demo',
    score,
    verdict,
    strengths,
    improvements,
    sampleAnswerVi,
    sampleAnswerEn,
  };
}

function normalizeStringList(raw, fallbackList) {
  if (!Array.isArray(raw)) return fallbackList;
  const cleaned = raw
    .map((x) => (typeof x === 'string' ? x.trim() : ''))
    .filter(Boolean)
    .slice(0, 4);
  return cleaned.length > 0 ? cleaned : fallbackList;
}

async function askInterviewQuestion(payload) {
  if (env.isDemoMode) {
    return buildMockInterviewQuestion(payload);
  }
  const prompt = buildAskInterviewPrompt(payload);
  try {
    const raw = await geminiService.callGemini(prompt, {
      timeoutMs: Math.max(env.geminiTimeoutMs, 25000),
      maxOutputTokens: 1536,
    });
    const parsed = parseJsonObject(raw);
    const interviewQuestion =
      typeof parsed?.interviewQuestion === 'string' ? parsed.interviewQuestion.trim() : '';
    if (interviewQuestion) {
      return {
        source: 'gemini',
        round: Number.isInteger(payload.round) && payload.round >= 1 ? payload.round : 1,
        interviewerGreeting:
          typeof parsed.interviewerGreeting === 'string' && parsed.interviewerGreeting.trim()
            ? parsed.interviewerGreeting.trim()
            : '',
        interviewQuestion,
        focusTopic:
          typeof parsed.focusTopic === 'string' && parsed.focusTopic.trim()
            ? parsed.focusTopic.trim()
            : payload.category || 'Flutter Interview',
        hintKeywords: normalizeStringList(parsed.hintKeywords, []),
      };
    }
  } catch (err) {
    console.warn('[Gemini Mock Interview Ask] Fallback to demo:', err.message);
  }
  return buildMockInterviewQuestion(payload);
}

async function evaluateInterviewAnswer(payload) {
  const fallback = buildMockInterviewEvaluation(payload);
  if (env.isDemoMode) {
    return fallback;
  }
  const prompt = buildEvaluateInterviewPrompt(payload);
  try {
    const raw = await geminiService.callGemini(prompt, {
      timeoutMs: Math.max(env.geminiTimeoutMs, 30000),
      maxOutputTokens: 2048,
    });
    const parsed = parseJsonObject(raw);
    const rawScore = Number(parsed?.score);
    const score = Number.isFinite(rawScore)
      ? Math.max(0, Math.min(10, Math.round(rawScore * 2) / 2))
      : fallback.score;
    const sampleAnswerVi =
      typeof parsed?.sampleAnswerVi === 'string' && parsed.sampleAnswerVi.trim()
        ? parsed.sampleAnswerVi.trim()
        : fallback.sampleAnswerVi;
    const sampleAnswerEn =
      typeof parsed?.sampleAnswerEn === 'string' && parsed.sampleAnswerEn.trim()
        ? parsed.sampleAnswerEn.trim()
        : fallback.sampleAnswerEn;

    return {
      source: 'gemini',
      score,
      verdict:
        typeof parsed?.verdict === 'string' && parsed.verdict.trim()
          ? parsed.verdict.trim()
          : fallback.verdict,
      strengths: normalizeStringList(parsed?.strengths, fallback.strengths),
      improvements: normalizeStringList(parsed?.improvements, fallback.improvements),
      sampleAnswerVi,
      sampleAnswerEn,
    };
  } catch (err) {
    console.warn('[Gemini Mock Interview Evaluate] Fallback to demo:', err.message);
    return fallback;
  }
}

module.exports = {
  askInterviewQuestion,
  evaluateInterviewAnswer,
  buildAskInterviewPrompt,
  buildEvaluateInterviewPrompt,
  buildMockInterviewQuestion,
  buildMockInterviewEvaluation,
};
