const geminiService = require('../services/gemini.service');
const interviewService = require('../services/interview.service');
const { HttpError } = require('../middlewares/error.middleware');

const MAX_TEXT = 1000;
const MAX_OCR_TEXT = 10000;
const MAX_OCR_QUESTIONS = 20;
const MAX_INTERVIEW_TEXT = 2500;
const VALID_LANGUAGES = ['vi', 'en'];
const VALID_INTERVIEW_LANGUAGES = ['vi', 'en', 'both'];
const VALID_CATEGORIES = ['grammar', 'vocabulary', 'flutter', 'network', 'dart'];

function requireString(body, field, maxLen = MAX_TEXT) {
  const value = body[field];
  if (typeof value !== 'string' || value.trim().length === 0) {
    throw new HttpError(400, `Thiếu hoặc sai trường "${field}"`);
  }
  if (value.length > maxLen) {
    throw new HttpError(400, `Trường "${field}" quá dài (tối đa ${maxLen} ký tự)`);
  }
  return value.trim();
}

/**
 * Body mong đợi:
 * {
 *   "question":       "string",
 *   "options":        ["A", "B", "C", "D"],
 *   "selectedAnswer": "string",
 *   "correctAnswer":  "string",
 *   "language":       "vi" | "en"          (mặc định "vi")
 *   "category":       "grammar" | "vocabulary" | "flutter" | "network" | "dart"  (optional)
 * }
 */
async function explainAnswer(req, res, next) {
  try {
    const body = req.body || {};
    const payload = {
      question:       requireString(body, 'question'),
      selectedAnswer: requireString(body, 'selectedAnswer'),
      correctAnswer:  requireString(body, 'correctAnswer'),
      options: Array.isArray(body.options)
        ? body.options
            .filter((o) => typeof o === 'string' && o.trim().length > 0)
            .slice(0, 6)
            .map((o) => o.trim().slice(0, MAX_TEXT))
        : [],
      language: VALID_LANGUAGES.includes(body.language) ? body.language : 'vi',
      // category là optional – dùng cho mock thông minh hơn theo chủ đề
      category: VALID_CATEGORIES.includes(body.category) ? body.category : undefined,
    };

    const result = await geminiService.explain(payload);
    res.json(result);
  } catch (err) {
    next(err);
  }
}

async function generateOcrQuestions(req, res, next) {
  try {
    const body = req.body || {};
    const ocrText = requireString(body, 'ocrText', MAX_OCR_TEXT);
    const category = typeof body.category === 'string' && body.category.trim().length > 0
      ? body.category.trim()
      : 'Khối 1. Ngôn ngữ Dart';
    // count = 0 (hoặc 'auto'/bỏ trống): tự động nhận toàn bộ câu có trong ảnh OCR (tối đa MAX_OCR_QUESTIONS).
    // count >= 1: ép tạo đúng số lượng yêu cầu (giới hạn tối đa MAX_OCR_QUESTIONS).
    const rawCount = body.count;
    let count = 0;
    if (Number.isInteger(rawCount) && rawCount >= 1) {
      count = Math.min(rawCount, MAX_OCR_QUESTIONS);
    }

    const result = await geminiService.generateQuestionsFromOcr({
      ocrText,
      category,
      count,
    });
    res.json(result);
  } catch (err) {
    next(err);
  }
}

async function createStudyPlan(req, res, next) {
  try {
    const body = req.body || {};
    const stats = Array.isArray(body.stats) ? body.stats.slice(0, 25) : [];
    const result = await geminiService.generateStudyPlan({ stats });
    res.json(result);
  } catch (err) {
    next(err);
  }
}

function optionalString(body, field, maxLen = MAX_TEXT) {
  const value = body[field];
  if (typeof value !== 'string') return '';
  return value.trim().slice(0, maxLen);
}

async function mockInterview(req, res, next) {
  try {
    const body = req.body || {};
    const action = body.action === 'evaluate' ? 'evaluate' : (body.action === 'ask' ? 'ask' : null);
    if (!action) {
      throw new HttpError(400, 'Trường "action" phải là "ask" hoặc "evaluate"');
    }

    const question = requireString(body, 'question', MAX_TEXT);
    const category = optionalString(body, 'category', 200) || 'Khối 1. Ngôn ngữ Dart';
    const correctAnswer = optionalString(body, 'correctAnswer', MAX_TEXT);
    const selectedAnswer = optionalString(body, 'selectedAnswer', MAX_TEXT);
    const userQuizOutcome = body.userQuizOutcome === 'wrong' ? 'wrong' : 'correct';
    const language = VALID_INTERVIEW_LANGUAGES.includes(body.language) ? body.language : 'vi';
    const level = typeof body.level === 'string' ? body.level.trim().toLowerCase() : 'junior';
    const round = Number.isInteger(body.round) && body.round >= 1 ? Math.min(body.round, 20) : 1;

    if (action === 'ask') {
      const previousQuestions = Array.isArray(body.previousQuestions)
        ? body.previousQuestions
            .filter((q) => typeof q === 'string' && q.trim().length > 0)
            .slice(-10)
            .map((q) => q.trim().slice(0, MAX_TEXT))
        : [];
      const result = await interviewService.askInterviewQuestion({
        question,
        category,
        correctAnswer,
        selectedAnswer,
        userQuizOutcome,
        language,
        level,
        round,
        previousQuestions,
      });
      res.json(result);
      return;
    }

    const interviewQuestion = requireString(body, 'interviewQuestion', MAX_INTERVIEW_TEXT);
    const answer = requireString(body, 'answer', MAX_INTERVIEW_TEXT);
    const result = await interviewService.evaluateInterviewAnswer({
      question,
      category,
      correctAnswer,
      interviewQuestion,
      answer,
      language,
      level,
      round,
    });
    res.json(result);
  } catch (err) {
    next(err);
  }
}

module.exports = { explainAnswer, generateOcrQuestions, createStudyPlan, mockInterview };

