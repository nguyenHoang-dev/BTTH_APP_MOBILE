const { Router } = require('express');
const {
  explainAnswer,
  generateOcrQuestions,
  createStudyPlan,
} = require('../controllers/explain.controller');
const { aiRateLimiter } = require('../middlewares/rate_limit.middleware');

const router = Router();

// POST /api/explain (giới hạn tối đa 15 lượt gọi / phút / IP)
router.post('/', aiRateLimiter, explainAnswer);

// POST /api/explain/ocr-questions (Sinh bộ câu hỏi trắc nghiệm song ngữ từ văn bản OCR)
router.post('/ocr-questions', aiRateLimiter, generateOcrQuestions);

// POST /api/explain/study-plan (Phân tích lộ trình ôn tập AI từ thống kê 20 khối kiến thức)
router.post('/study-plan', aiRateLimiter, createStudyPlan);

module.exports = router;


