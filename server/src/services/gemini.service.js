const env = require('../config/env');
const { buildExplainPrompt } = require('./prompt.builder');
const { buildMockExplanation } = require('./mock.service');
const { HttpError } = require('../middlewares/error.middleware');

const GEMINI_BASE = 'https://generativelanguage.googleapis.com/v1beta/models';
const MAX_OCR_QUESTIONS = 20;

/** Gemini đôi khi bọc JSON trong ```json ... ``` hoặc trả thiếu trường => chuẩn hóa về đủ 4 trường string. */
function parseModelJson(text) {
  const cleaned = text.replace(/```json|```/gi, '').trim();
  try {
    const parsed = JSON.parse(cleaned);
    if (parsed && typeof parsed === 'object' && !Array.isArray(parsed)) {
      return {
        whyWrong: typeof parsed.whyWrong === 'string' ? parsed.whyWrong.trim() : '',
        correctExplanation:
          typeof parsed.correctExplanation === 'string' ? parsed.correctExplanation.trim() : '',
        example: typeof parsed.example === 'string' ? parsed.example.trim() : '',
        tip: typeof parsed.tip === 'string' ? parsed.tip.trim() : '',
      };
    }
  } catch {
    // Bỏ qua lỗi parse để fallback xuống dưới.
  }
  // Không parse được -> trả nguyên văn vào whyWrong để app vẫn hiển thị được.
  return { whyWrong: cleaned, correctExplanation: '', example: '', tip: '' };
}

async function requestGeminiModel(model, prompt, timeoutMs, maxOutputTokens = 4096) {
  const url = `${GEMINI_BASE}/${model}:generateContent`;
  let response;
  try {
    // Node >= 18 có sẵn fetch + AbortSignal.timeout -> không cần SDK, server siêu nhẹ.
    response = await fetch(url, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        'x-goog-api-key': env.geminiApiKey, // Key chỉ tồn tại ở server.
      },
      body: JSON.stringify({
        contents: [{ role: 'user', parts: [{ text: prompt }] }],
        generationConfig: {
          temperature: 0.35,
          responseMimeType: 'application/json',
          maxOutputTokens,
        },
      }),
      signal: AbortSignal.timeout(timeoutMs),
    });
  } catch (err) {
    if (err.name === 'TimeoutError' || err.name === 'AbortError') {
      throw new HttpError(504, 'Gemini phản hồi quá lâu, vui lòng thử lại.');
    }
    throw new HttpError(502, 'Không kết nối được tới Gemini.');
  }

  if (!response.ok) {
    const detail = await response.text().catch(() => '');
    console.error(`[Gemini:${model}] HTTP ${response.status}: ${detail.slice(0, 300)}`);
    return { ok: false, status: response.status };
  }

  const data = await response.json();
  const text = data?.candidates?.[0]?.content?.parts?.map((p) => p.text).join('') ?? '';
  if (!text) throw new HttpError(502, 'AI không trả về nội dung.');
  return { ok: true, text };
}

async function callGemini(prompt, { timeoutMs, maxOutputTokens } = {}) {
  const models = [...new Set([env.geminiModel, 'gemini-2.5-flash'])];
  const effectiveTimeout = timeoutMs ?? env.geminiTimeoutMs;
  const effectiveTokens = maxOutputTokens ?? 4096;
  let lastStatus = 502;

  for (let i = 0; i < models.length; i += 1) {
    const result = await requestGeminiModel(
      models[i],
      prompt,
      effectiveTimeout,
      effectiveTokens,
    );
    if (result.ok) return result.text;

    lastStatus = result.status;
    const isRetryableStatus = lastStatus === 503 || lastStatus === 429 || lastStatus === 404;
    if (!isRetryableStatus || i === models.length - 1) break;
    console.warn(`[Gemini] Model ${models[i]} trả HTTP ${lastStatus}, tự chuyển sang ${models[i + 1]}...`);
  }

  if (lastStatus === 429) {
    throw new HttpError(429, 'AI đang quá tải (hết hạn mức), vui lòng thử lại sau ít phút.');
  }
  throw new HttpError(502, 'Dịch vụ AI tạm thời không khả dụng.');
}

async function explain(payload) {
  if (env.isDemoMode) {
    return { source: 'demo', ...buildMockExplanation(payload) };
  }
  const text = await callGemini(buildExplainPrompt(payload));
  return { source: 'gemini', ...parseModelJson(text) };
}

function isEnglishCategory(category) {
  return /tiếng anh|english|grammar|vocabulary/i.test(category || '');
}

/** Ước lượng số câu hỏi đánh số có sẵn trong văn bản OCR (ví dụ 1., Câu 2:, Question 3...). */
function estimateQuestionCountFromOcr(ocrText) {
  if (typeof ocrText !== 'string' || !ocrText.trim()) return 0;
  const numbers = new Set();
  const lines = ocrText.split(/\r?\n/);
  const lineStartRegex = /^(?:(?:câu|question|q\.?)\s*)?(\d{1,2})\s*[.:)\]-]\s*[A-Za-zÀ-ỹ"_(\[]/i;
  const inlineKeywordRegex = /\b(?:câu|question)\s+(\d{1,2})\s*[.:)\]-]?/gi;

  for (const rawLine of lines) {
    const line = rawLine.trim();
    if (!line) continue;
    const match = line.match(lineStartRegex);
    if (match) {
      const n = Number(match[1]);
      if (n >= 1 && n <= 30) numbers.add(n);
    }
    let inlineMatch;
    inlineKeywordRegex.lastIndex = 0;
    while ((inlineMatch = inlineKeywordRegex.exec(line)) !== null) {
      const n = Number(inlineMatch[1]);
      if (n >= 1 && n <= 30) numbers.add(n);
    }
  }

  if (numbers.size < 2) return 0;
  return Math.min(numbers.size, MAX_OCR_QUESTIONS);
}

function buildMockGeneratedQuestions(ocrText, category, count = 3) {
  const snippet = (ocrText || (isEnglishCategory(category) ? 'English Grammar & Vocabulary' : 'Flutter & Dart'))
    .trim()
    .slice(0, 80);
  const cat = category || 'Khối 1. Ngôn ngữ Dart';
  const resolvedCount =
    Number.isInteger(count) && count >= 1
      ? Math.min(count, MAX_OCR_QUESTIONS)
      : Math.max(4, estimateQuestionCountFromOcr(ocrText) || 5);

  const bank = isEnglishCategory(cat)
    ? [
        {
          id: 901,
          category: cat,
          question: {
            en: `Based on the OCR text "${snippet}", which tense describes an action completed before another past action or time?`,
            vi: `Từ đoạn văn bản OCR "${snippet}", thì nào thường dùng để diễn tả hành động đã hoàn thành trước một thời điểm hoặc hành động khác trong quá khứ?`,
          },
          options: [
            { en: 'Past Perfect', vi: 'Past Perfect (Quá khứ hoàn thành)' },
            { en: 'Present Continuous', vi: 'Present Continuous (Hiện tại tiếp diễn)' },
            { en: 'Future Simple', vi: 'Future Simple (Tương lai đơn)' },
            { en: 'Present Simple', vi: 'Present Simple (Hiện tại đơn)' },
          ],
          correctIndex: 0,
          explanation: {
            en: 'The Past Perfect tense (had + past participle) indicates an action completed prior to another past point or event.',
            vi: 'Thì Past Perfect (had + V3/ed) diễn tả một hành động xảy ra và hoàn tất trước một mốc thời gian hoặc hành động khác trong quá khứ.',
          },
        },
        {
          id: 902,
          category: cat,
          question: {
            en: 'In a Second Conditional sentence, which tense is used in the "If" clause?',
            vi: 'Trong câu điều kiện loại 2 (Second Conditional), mệnh đề "If" chia ở thì nào?',
          },
          options: [
            { en: 'Present Simple', vi: 'Present Simple (Hiện tại đơn)' },
            { en: 'Past Simple', vi: 'Past Simple (Quá khứ đơn)' },
            { en: 'Present Perfect', vi: 'Present Perfect (Hiện tại hoàn thành)' },
            { en: 'Future Continuous', vi: 'Future Continuous (Tương lai tiếp diễn)' },
          ],
          correctIndex: 1,
          explanation: {
            en: 'The Second Conditional uses Past Simple in the if-clause to express unreal or hypothetical situations in the present.',
            vi: 'Câu điều kiện loại 2 giả định điều không có thật ở hiện tại: If + S + V2/ed (Past Simple), S + would/could + V.',
          },
        },
        {
          id: 903,
          category: cat,
          question: {
            en: 'Which pair of words are common synonyms in English reading comprehension?',
            vi: 'Cặp từ nào sau đây là từ đồng nghĩa (synonyms) thường gặp trong phần đọc hiểu Tiếng Anh?',
          },
          options: [
            { en: 'expand — shrink', vi: 'mở rộng — thu hẹp (trái nghĩa)' },
            { en: 'essential — crucial', vi: 'thiết yếu — cực kỳ quan trọng (đồng nghĩa)' },
            { en: 'ancient — modern', vi: 'cổ đại — hiện đại (trái nghĩa)' },
            { en: 'accept — refuse', vi: 'chấp nhận — từ chối (trái nghĩa)' },
          ],
          correctIndex: 1,
          explanation: {
            en: '"Essential" and "crucial" both mean extremely important or necessary; the other pairs are antonyms.',
            vi: '"Essential" và "crucial" đều mang nghĩa "thiết yếu, cực kỳ quan trọng", các cặp còn lại là từ trái nghĩa.',
          },
        },
        {
          id: 904,
          category: cat,
          question: {
            en: 'Choose the correct relative pronoun for people as a subject: "The student _____ won the prize is my friend."',
            vi: 'Chọn đại từ quan hệ đúng chỉ người làm chủ ngữ: "Học sinh _____ giành giải thưởng là bạn của tôi."',
          },
          options: [
            { en: 'which', vi: 'dùng cho vật' },
            { en: 'who', vi: 'dùng cho người (chủ ngữ)' },
            { en: 'whose', vi: 'dùng để chỉ sở hữu' },
            { en: 'where', vi: 'dùng để chỉ nơi chốn' },
          ],
          correctIndex: 1,
          explanation: {
            en: '"Who" refers to people and functions as the subject of the relative clause.',
            vi: '"Who" dùng thay thế cho danh từ chỉ người và đóng vai trò chủ ngữ trong mệnh đề quan hệ.',
          },
        },
        {
          id: 905,
          category: cat,
          question: {
            en: 'Which preposition correctly completes the phrase: "She is interested _____ learning English."?',
            vi: 'Giới từ nào điền đúng vào cụm: "Cô ấy thích thú _____ việc học Tiếng Anh."?',
          },
          options: [
            { en: 'on', vi: 'trên' },
            { en: 'at', vi: 'tại' },
            { en: 'in', vi: 'trong / với (interested in)' },
            { en: 'for', vi: 'cho' },
          ],
          correctIndex: 2,
          explanation: {
            en: 'The adjective "interested" is followed by the preposition "in" + noun/V-ing.',
            vi: 'Cấu trúc cố định "be interested in + danh từ/V-ing" có nghĩa là hứng thú, quan tâm tới điều gì.',
          },
        },
        {
          id: 906,
          category: cat,
          question: {
            en: 'Which passive voice form matches: "They built this bridge in 2020."?',
            vi: 'Câu bị động nào đúng với câu: "Họ đã xây cây cầu này vào năm 2020."?',
          },
          options: [
            { en: 'This bridge is built in 2020.', vi: 'Cây cầu này được xây (hiện tại đơn - sai thì).' },
            { en: 'This bridge was built in 2020.', vi: 'Cây cầu này đã được xây vào năm 2020.' },
            { en: 'This bridge has built in 2020.', vi: 'Sai cấu trúc bị động.' },
            { en: 'This bridge were built in 2020.', vi: 'Sai hòa hợp chủ ngữ số ít.' },
          ],
          correctIndex: 1,
          explanation: {
            en: 'Past Simple passive for a singular subject uses "was + past participle (built)".',
            vi: 'Bị động thì Quá khứ đơn với chủ ngữ số ít dùng cấu trúc: S + was + V3/ed.',
          },
        },
      ]
    : [
        {
          id: 901,
          category: cat,
          question: {
            vi: `Từ nội dung OCR "${snippet}", cơ chế nào trong Flutter giúp cập nhật giao diện khi dữ liệu thay đổi?`,
            en: `From the OCR snippet "${snippet}", which mechanism in Flutter updates the UI when data changes?`,
          },
          options: [
            { vi: 'Gọi setState() hoặc notifyListeners()', en: 'Calling setState() or notifyListeners()' },
            { vi: 'Chỉnh sửa trực tiếp file AndroidManifest.xml', en: 'Directly editing AndroidManifest.xml' },
            { vi: 'Khởi động lại toàn bộ hệ điều hành', en: 'Restarting the entire operating system' },
            { vi: 'Xoá bộ nhớ đệm Gradle', en: 'Clearing the Gradle cache' },
          ],
          correctIndex: 0,
          explanation: {
            vi: 'Trong Flutter, setState() (StatefulWidget) và notifyListeners() (ChangeNotifier/Provider) kích hoạt framework dựng lại (rebuild) các widget phụ thuộc.',
            en: 'In Flutter, setState() and notifyListeners() trigger the framework to rebuild dependent widgets.',
          },
        },
        {
          id: 902,
          category: cat,
          question: {
            vi: 'Khi tối ưu hiệu năng cho đoạn mã Flutter vừa quét OCR, từ khóa nào giúp tránh khởi tạo lại Widget tĩnh?',
            en: 'When optimizing performance for the scanned Flutter code, which keyword avoids recreating immutable widgets?',
          },
          options: [
            { vi: 'dynamic', en: 'dynamic' },
            { vi: 'const', en: 'const' },
            { vi: 'late', en: 'late' },
            { vi: 'var', en: 'var' },
          ],
          correctIndex: 1,
          explanation: {
            vi: 'Constructor const giúp Flutter tái sử dụng cùng một instance Widget trong bộ nhớ và bỏ qua bước rebuild không cần thiết.',
            en: 'A const constructor allows Flutter to canonicalize and reuse the widget instance across rebuilds.',
          },
        },
        {
          id: 903,
          category: cat,
          question: {
            vi: 'Trong kiến trúc Clean Architecture + Provider, tầng nào chịu trách nhiệm gọi API hoặc truy vấn SQLite?',
            en: 'In Clean Architecture + Provider, which layer is responsible for calling APIs or querying SQLite?',
          },
          options: [
            { vi: 'Widget (UI Layer)', en: 'Widget (UI Layer)' },
            { vi: 'Repository & Service Layer', en: 'Repository & Service Layer' },
            { vi: 'ThemeData', en: 'ThemeData' },
            { vi: 'Navigator', en: 'Navigator' },
          ],
          correctIndex: 1,
          explanation: {
            vi: 'Tầng Repository và Service đóng gói toàn bộ truy cập mạng (Dio) và cơ sở dữ liệu (sqflite), giúp UI và Provider tách biệt hoàn toàn.',
            en: 'The Repository and Service layer encapsulates network (Dio) and database (sqflite) access.',
          },
        },
        {
          id: 904,
          category: cat,
          question: {
            vi: 'Phương thức vòng đời nào của State được dùng để giải phóng TextEditingController hoặc Stream?',
            en: 'Which State lifecycle method is used to dispose of a TextEditingController or Stream?',
          },
          options: [
            { vi: 'initState()', en: 'initState()' },
            { vi: 'build()', en: 'build()' },
            { vi: 'dispose()', en: 'dispose()' },
            { vi: 'didChangeDependencies()', en: 'didChangeDependencies()' },
          ],
          correctIndex: 2,
          explanation: {
            vi: 'dispose() được gọi một lần khi State bị gỡ khỏi cây Widget vĩnh viễn, giúp tránh rò rỉ bộ nhớ.',
            en: 'dispose() runs once when the State object is permanently removed from the widget tree.',
          },
        },
        {
          id: 905,
          category: cat,
          question: {
            vi: 'Để lắng nghe thay đổi Provider chỉ dùng khi gọi hành động (như trong onPressed) mà không rebuild Widget, ta dùng gì?',
            en: 'To access a Provider inside an onPressed callback without subscribing to rebuilds, which method should be used?',
          },
          options: [
            { vi: 'context.watch<T>()', en: 'context.watch<T>()' },
            { vi: 'context.read<T>()', en: 'context.read<T>()' },
            { vi: 'FutureBuilder', en: 'FutureBuilder' },
            { vi: 'StreamBuilder', en: 'StreamBuilder' },
          ],
          correctIndex: 1,
          explanation: {
            vi: 'context.read<T>() chỉ đọc instance Provider một lần trong callback mà không đăng ký lắng nghe thay đổi.',
            en: 'context.read<T>() retrieves the provider without listening for notifications.',
          },
        },
        {
          id: 906,
          category: cat,
          question: {
            vi: 'Widget nào trong Flutter 3.16+ thay thế WillPopScope để kiểm soát thao tác quay lại màn hình?',
            en: 'Which widget in Flutter 3.16+ replaces WillPopScope to handle back navigation?',
          },
          options: [
            { vi: 'PopScope', en: 'PopScope' },
            { vi: 'AbsorbPointer', en: 'AbsorbPointer' },
            { vi: 'SafeArea', en: 'SafeArea' },
            { vi: 'Hero', en: 'Hero' },
          ],
          correctIndex: 0,
          explanation: {
            vi: 'PopScope hỗ trợ predictive back gesture trên Android mới và thay thế cho WillPopScope đã deprecated.',
            en: 'PopScope supports Android predictive back gestures and replaces the deprecated WillPopScope.',
          },
        },
      ];

  const results = [];
  for (let i = 0; i < resolvedCount; i += 1) {
    const base = bank[i % bank.length];
    const round = Math.floor(i / bank.length);
    results.push({
      ...base,
      id: 901 + i,
      question:
        round === 0
          ? base.question
          : {
              en: `[Extra #${i + 1}] ${base.question.en}`,
              vi: `[Mở rộng #${i + 1}] ${base.question.vi}`,
            },
    });
  }
  return results;
}

function buildOcrQuestionsPrompt({ ocrText, category, count = 0 }) {
  const isEnglish = isEnglishCategory(category);
  const estimated = estimateQuestionCountFromOcr(ocrText);
  const isAutoCount = !Number.isInteger(count) || count <= 0;
  const safeCount = isAutoCount ? 0 : Math.min(count, MAX_OCR_QUESTIONS);

  let countInstruction;
  if (isAutoCount) {
    countInstruction = estimated > 0
      ? `Phát hiện văn bản OCR có khoảng ${estimated} câu hỏi đánh số (tối đa ${MAX_OCR_QUESTIONS}). Hãy đọc TOÀN BỘ từ đầu đến cuối và trích xuất/chuyển đổi ĐẦY ĐỦ TẤT CẢ các câu hỏi xuất hiện trong văn bản OCR theo đúng thứ tự (ít nhất ${estimated} câu nếu đều có trong ảnh, TUYỆT ĐỐI KHÔNG dừng lại ở 3 câu đầu tiên).`
      : `Hãy đọc TOÀN BỘ văn bản OCR từ đầu đến cuối (TUYỆT ĐỐI KHÔNG dừng lại ở 3 câu đầu tiên):
- Nếu văn bản OCR chứa sẵn danh sách nhiều câu hỏi / bài tập / câu trắc nghiệm (dù đánh số hay không), hãy trích xuất và chuẩn hóa ĐẦY ĐỦ TẤT CẢ các câu đó theo đúng thứ tự (tối đa ${MAX_OCR_QUESTIONS} câu).
- Nếu văn bản OCR là đoạn lý thuyết, bài đọc hoặc đoạn mã (chưa có câu hỏi sẵn), hãy tự tạo từ 4 đến 8 câu hỏi trắc nghiệm bao quát toàn bộ nội dung (tối thiểu 3 câu).`;
  } else {
    countInstruction = `Hãy đọc TOÀN BỘ văn bản OCR từ đầu đến cuối và tạo ĐÚNG ${safeCount} câu hỏi trắc nghiệm song ngữ thuộc chủ đề "${category}". Nếu ảnh đã có sẵn câu hỏi thì trích xuất lần lượt theo đúng thứ tự từ câu 1 đến đủ ${safeCount} câu (không dừng ở 3 câu đầu); nếu ảnh có ít hơn ${safeCount} câu thì tạo thêm câu mới bám sát nội dung OCR cho đủ ${safeCount} câu.`;
  }

  if (isEnglish) {
    return `Bạn là giảng viên Tiếng Anh chuyên ôn luyện trắc nghiệm song ngữ (Ngữ pháp, Từ vựng, Đọc hiểu).
Dựa trên tài liệu Tiếng Anh trích xuất từ ảnh chụp (OCR) dưới đây thuộc chủ đề "${category}", hãy thực hiện:
${countInstruction}

QUY TẮC NGÔN NGỮ BẮT BUỘC CHO TÀI LIỆU TIẾNG ANH:
1. Trường "en" (câu hỏi, 4 đáp án, giải thích) PHẢI hoàn toàn bằng Tiếng Anh chuẩn xác. Nếu văn bản OCR đã có sẵn câu hỏi và các đáp án A/B/C/D tiếng Anh thì giữ nguyên nội dung tiếng Anh gốc (chỉ sửa nhẹ lỗi chính tả/dấu câu do quét OCR nếu có).
2. Trường "vi" PHẢI là bản dịch nghĩa tiếng Việt và giải thích bằng Tiếng Việt tương ứng với phần "en" ở trên (với đáp án là từ đơn ngắn gọn, hãy kèm nghĩa tiếng Việt ngắn gọn ví dụ "went (đã đi)").
3. Luôn cung cấp đủ 4 phương án trả lời trong "options" và xác định chính xác "correctIndex" (0..3).

Đoạn văn bản OCR:
"""
${ocrText}
"""

Trả về DUY NHẤT một JSON object theo đúng schema sau (không kèm markdown):
{
  "questions": [
    {
      "category": "${category}",
      "question": {
        "en": "Original/clean English question...",
        "vi": "Bản dịch câu hỏi sang tiếng Việt..."
      },
      "options": [
        { "en": "English option A...", "vi": "Nghĩa tiếng Việt A..." },
        { "en": "English option B...", "vi": "Nghĩa tiếng Việt B..." },
        { "en": "English option C...", "vi": "Nghĩa tiếng Việt C..." },
        { "en": "English option D...", "vi": "Nghĩa tiếng Việt D..." }
      ],
      "correctIndex": 0,
      "explanation": {
        "en": "Clear English grammar/vocabulary explanation...",
        "vi": "Giải thích chi tiết bằng tiếng Việt..."
      }
    }
  ]
}`;
  }

  return `Bạn là giảng viên lập trình Flutter & Dart.
Dựa trên đoạn văn bản/mã nguồn trích xuất từ ảnh chụp (OCR) dưới đây thuộc chủ đề "${category}", hãy thực hiện:
${countInstruction}

Luôn cung cấp đủ 4 phương án trả lời trong "options" và xác định chính xác "correctIndex" (0..3).

Đoạn văn bản OCR:
"""
${ocrText}
"""

Trả về DUY NHẤT một JSON object theo đúng schema sau (không kèm markdown):
{
  "questions": [
    {
      "category": "${category}",
      "question": { "vi": "Câu hỏi tiếng Việt...", "en": "English question..." },
      "options": [
        { "vi": "Đáp án A...", "en": "Option A..." },
        { "vi": "Đáp án B...", "en": "Option B..." },
        { "vi": "Đáp án C...", "en": "Option C..." },
        { "vi": "Đáp án D...", "en": "Option D..." }
      ],
      "correctIndex": 0,
      "explanation": { "vi": "Giải thích tiếng Việt...", "en": "English explanation..." }
    }
  ]
}`;
}

function normalizeQuestionItem(item, fallbackCategory, index) {
  if (!item || typeof item !== 'object') return null;
  const rawQ = item.question;
  if (!rawQ || typeof rawQ !== 'object') return null;

  const qVi = typeof rawQ.vi === 'string' ? rawQ.vi.trim() : '';
  const qEn = typeof rawQ.en === 'string' ? rawQ.en.trim() : '';
  if (!qVi && !qEn) return null;

  const rawOpts = Array.isArray(item.options) ? item.options : [];
  const options = rawOpts
    .map((opt) => {
      if (typeof opt === 'string' && opt.trim()) {
        return { vi: opt.trim(), en: opt.trim() };
      }
      if (opt && typeof opt === 'object') {
        const oVi = typeof opt.vi === 'string' ? opt.vi.trim() : '';
        const oEn = typeof opt.en === 'string' ? opt.en.trim() : '';
        if (!oVi && !oEn) return null;
        return { vi: oVi || oEn, en: oEn || oVi };
      }
      return null;
    })
    .filter(Boolean);

  if (options.length < 2) return null;

  const rawIdx = Number(item.correctIndex);
  const correctIndex = Number.isInteger(rawIdx) && rawIdx >= 0 && rawIdx < options.length ? rawIdx : 0;

  let explanation = undefined;
  if (item.explanation && typeof item.explanation === 'object') {
    const eVi = typeof item.explanation.vi === 'string' ? item.explanation.vi.trim() : '';
    const eEn = typeof item.explanation.en === 'string' ? item.explanation.en.trim() : '';
    if (eVi || eEn) {
      explanation = { vi: eVi || eEn, en: eEn || eVi };
    }
  }

  return {
    id: Number.isInteger(item.id) ? item.id : 901 + index,
    category: typeof item.category === 'string' && item.category.trim() ? item.category.trim() : fallbackCategory,
    question: { vi: qVi || qEn, en: qEn || qVi },
    options,
    correctIndex,
    ...(explanation ? { explanation } : {}),
  };
}

function recoverQuestionObjectsFromBrokenJson(text) {
  const qKeyIdx = text.indexOf('"questions"');
  const arrStart = qKeyIdx !== -1 ? text.indexOf('[', qKeyIdx) : text.indexOf('[');
  if (arrStart === -1) return [];

  const recovered = [];
  let inString = false;
  let escaped = false;
  let depth = 0;
  let itemStart = -1;

  for (let i = arrStart + 1; i < text.length; i += 1) {
    const ch = text[i];
    if (inString) {
      if (escaped) {
        escaped = false;
      } else if (ch === '\\') {
        escaped = true;
      } else if (ch === '"') {
        inString = false;
      }
      continue;
    }

    if (ch === '"') {
      inString = true;
      continue;
    }
    if (ch === '{') {
      if (depth === 0) itemStart = i;
      depth += 1;
    } else if (ch === '}') {
      if (depth > 0) {
        depth -= 1;
        if (depth === 0 && itemStart !== -1) {
          try {
            const obj = JSON.parse(text.slice(itemStart, i + 1));
            if (obj && typeof obj === 'object') recovered.push(obj);
          } catch {
            // Bỏ qua item lỗi cú pháp để giữ lại các câu hợp lệ khác.
          }
          itemStart = -1;
        }
      }
    } else if (ch === ']' && depth === 0) {
      break;
    }
  }
  return recovered;
}

function parseOcrQuestionsJson(raw, fallbackCategory) {
  const cleaned = String(raw || '').replace(/```json|```/gi, '').trim();
  let list = null;

  try {
    const parsed = JSON.parse(cleaned);
    list = Array.isArray(parsed) ? parsed : parsed?.questions;
  } catch {
    const objStart = cleaned.indexOf('{');
    const objEnd = cleaned.lastIndexOf('}');
    if (objStart !== -1 && objEnd > objStart) {
      try {
        const parsed = JSON.parse(cleaned.slice(objStart, objEnd + 1));
        list = Array.isArray(parsed) ? parsed : parsed?.questions;
      } catch {
        list = recoverQuestionObjectsFromBrokenJson(cleaned);
      }
    } else {
      list = recoverQuestionObjectsFromBrokenJson(cleaned);
    }
  }

  if (!Array.isArray(list) || list.length === 0) {
    throw new Error('Không phân tích được JSON câu hỏi từ Gemini.');
  }

  return list
    .map((item, idx) => normalizeQuestionItem(item, fallbackCategory, idx))
    .filter(Boolean);
}

async function generateQuestionsFromOcr({ ocrText, category, count = 0 }) {
  const safeCategory = category || 'Khối 1. Ngôn ngữ Dart';
  if (env.isDemoMode) {
    return {
      source: 'demo',
      questions: buildMockGeneratedQuestions(ocrText, safeCategory, count),
    };
  }

  const prompt = buildOcrQuestionsPrompt({ ocrText, category: safeCategory, count });

  try {
    const raw = await callGemini(prompt, {
      timeoutMs: Math.max(env.geminiTimeoutMs, 55000),
      maxOutputTokens: 16384,
    });
    const questions = parseOcrQuestionsJson(raw, safeCategory);
    if (questions.length > 0) {
      return { source: 'gemini', questions };
    }
  } catch (err) {
    console.warn('[Gemini OCR Generator] Fallback to demo questions:', err.message);
  }
  return {
    source: 'demo',
    questions: buildMockGeneratedQuestions(ocrText, safeCategory, count),
  };
}

async function generateStudyPlan({ stats }) {
  const safeStats = Array.isArray(stats) ? stats : [];
  const sorted = [...safeStats].sort((a, b) => (a.accuracy ?? 0) - (b.accuracy ?? 0));
  const weakest = sorted.slice(0, 3).map((s) => `${s.category} (${Math.round((s.accuracy ?? 0) * 100)}%)`);

  const fallbackPlan = {
    source: 'demo',
    summary: weakest.length > 0
      ? `Hệ thống phát hiện ${weakest.length} khối kiến thức cần ưu tiên củng cố: ${weakest.join(', ')}.`
      : 'Bạn đã có nền tảng tốt, hãy tiếp tục duy trì luyện tập đều đặn trên cả 20 khối kiến thức.',
    schedule: [
      `Giai đoạn 1 (Ngày 1-2): Ôn tập chuyên sâu khối yếu nhất (${sorted[0]?.category || 'Khối 1. Ngôn ngữ Dart'}) qua Chế độ Luyện tập và đọc kỹ giải thích AI.`,
      `Giai đoạn 2 (Ngày 3-4): Làm lại toàn bộ danh sách "Ôn lại các câu đã làm sai" (Mistake Bank) cho đến khi tỷ lệ đúng đạt trên 80%.`,
      'Giai đoạn 3 (Ngày 5): Làm đề Thi thử 15 câu khắc phục điểm yếu để kiểm tra lại tốc độ và độ chính xác.',
    ],
    tip: 'Khi gặp câu hỏi chứa đoạn code dài, hãy chú ý vào vòng đời Widget (initState, build, dispose) và từ khóa const/final.',
  };

  if (env.isDemoMode || safeStats.length === 0) {
    return fallbackPlan;
  }

  const statsText = sorted
    .map((s) => `- ${s.category}: đúng ${s.correct}/${s.total} (${Math.round((s.accuracy ?? 0) * 100)}%)`)
    .join('\n');

  const prompt = `Bạn là cố vấn học tập Flutter & Dart. Dựa trên thống kê lịch sử làm bài của sinh viên theo các khối kiến thức dưới đây:
${statsText}

Hãy phân tích lỗ hổng kiến thức và trả về DUY NHẤT một JSON object theo đúng cấu trúc:
{
  "summary": "Nhận xét tổng quan 1-2 câu về điểm mạnh và điểm yếu lớn nhất của sinh viên",
  "schedule": [
    "Bước 1: ...",
    "Bước 2: ...",
    "Bước 3: ..."
  ],
  "tip": "1 mẹo học tập hoặc chiến thuật làm bài trắc nghiệm Flutter thực tế"
}`;

  try {
    const raw = await callGemini(prompt);
    const cleaned = raw.replace(/```json|```/gi, '').trim();
    const parsed = JSON.parse(cleaned);
    if (parsed && typeof parsed.summary === 'string' && Array.isArray(parsed.schedule)) {
      return {
        source: 'gemini',
        summary: parsed.summary,
        schedule: parsed.schedule.map((s) => String(s)),
        tip: typeof parsed.tip === 'string' ? parsed.tip : fallbackPlan.tip,
      };
    }
  } catch (err) {
    console.warn('[Gemini Study Plan] Fallback to demo study plan:', err.message);
  }
  return fallbackPlan;
}

module.exports = {
  explain,
  generateQuestionsFromOcr,
  generateStudyPlan,
  buildOcrQuestionsPrompt,
  buildMockGeneratedQuestions,
  isEnglishCategory,
  estimateQuestionCountFromOcr,
  parseOcrQuestionsJson,
  callGemini,
};

