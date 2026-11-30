const env = require('../config/env');
const { buildExplainPrompt } = require('./prompt.builder');
const { buildMockExplanation } = require('./mock.service');
const { HttpError } = require('../middlewares/error.middleware');

const GEMINI_BASE = 'https://generativelanguage.googleapis.com/v1beta/models';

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

async function callGemini(prompt) {
  const url = `${GEMINI_BASE}/${env.geminiModel}:generateContent`;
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
        generationConfig: { temperature: 0.4, responseMimeType: 'application/json' },
      }),
      signal: AbortSignal.timeout(env.geminiTimeoutMs),
    });
  } catch (err) {
    if (err.name === 'TimeoutError' || err.name === 'AbortError') {
      throw new HttpError(504, 'Gemini phản hồi quá lâu, vui lòng thử lại.');
    }
    throw new HttpError(502, 'Không kết nối được tới Gemini.');
  }

  if (!response.ok) {
    const detail = await response.text().catch(() => '');
    console.error(`[Gemini] HTTP ${response.status}: ${detail.slice(0, 300)}`);
    if (response.status === 429) {
      throw new HttpError(429, 'AI đang quá tải (hết hạn mức), vui lòng thử lại sau ít phút.');
    }
    throw new HttpError(502, 'Dịch vụ AI tạm thời không khả dụng.');
  }

  const data = await response.json();
  const text = data?.candidates?.[0]?.content?.parts?.map((p) => p.text).join('') ?? '';
  if (!text) throw new HttpError(502, 'AI không trả về nội dung.');
  return text;
}

async function explain(payload) {
  if (env.isDemoMode) {
    return { source: 'demo', ...buildMockExplanation(payload) };
  }
  const text = await callGemini(buildExplainPrompt(payload));
  return { source: 'gemini', ...parseModelJson(text) };
}

function buildMockGeneratedQuestions(ocrText, category) {
  const snippet = (ocrText || 'Flutter & Dart').trim().slice(0, 80);
  const cat = category || 'Khối 1. Ngôn ngữ Dart';
  return [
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
  ];
}

async function generateQuestionsFromOcr({ ocrText, category, count = 3 }) {
  const safeCategory = category || 'Khối 1. Ngôn ngữ Dart';
  if (env.isDemoMode) {
    return {
      source: 'demo',
      questions: buildMockGeneratedQuestions(ocrText, safeCategory).slice(0, count),
    };
  }

  const prompt = `Bạn là giảng viên lập trình Flutter & Dart. Dựa trên đoạn văn bản/mã nguồn trích xuất từ ảnh chụp (OCR) dưới đây, hãy tạo đúng ${count} câu hỏi trắc nghiệm song ngữ Việt - Anh thuộc chủ đề "${safeCategory}".

Đoạn văn bản OCR:
"""
${ocrText}
"""

Trả về DUY NHẤT một JSON object theo đúng schema sau (không kèm markdown):
{
  "questions": [
    {
      "category": "${safeCategory}",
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

  try {
    const raw = await callGemini(prompt);
    const cleaned = raw.replace(/```json|```/gi, '').trim();
    const parsed = JSON.parse(cleaned);
    const list = Array.isArray(parsed) ? parsed : parsed?.questions;
    if (Array.isArray(list) && list.length > 0) {
      return { source: 'gemini', questions: list };
    }
  } catch (err) {
    console.warn('[Gemini OCR Generator] Fallback to demo questions:', err.message);
  }
  return {
    source: 'demo',
    questions: buildMockGeneratedQuestions(ocrText, safeCategory).slice(0, count),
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

module.exports = { explain, generateQuestionsFromOcr, generateStudyPlan };

