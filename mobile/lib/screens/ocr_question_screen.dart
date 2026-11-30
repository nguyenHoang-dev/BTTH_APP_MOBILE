import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../models/localized_text.dart';
import '../models/question.dart';
import '../providers/ai_provider.dart';
import '../providers/practice_provider.dart';
import '../providers/quiz_provider.dart';
import '../repositories/ai_repository.dart';
import 'qr_question_screen.dart';

/// Màn hình Chụp ảnh đoạn code / đề bài giấy để trích xuất OCR (Google ML Kit)
/// và gửi lên máy chủ Gemini AI tự động sinh bộ câu hỏi trắc nghiệm song ngữ (Mục 2.2 / STT 6).
class OcrQuestionScreen extends StatefulWidget {
  const OcrQuestionScreen({super.key});

  @override
  State<OcrQuestionScreen> createState() => _OcrQuestionScreenState();
}

class _OcrQuestionScreenState extends State<OcrQuestionScreen> {
  final ImagePicker _picker = ImagePicker();
  final TextEditingController _ocrTextController = TextEditingController();

  String _selectedCategory = 'Khối 12. Quản lý trạng thái';
  bool _hasManualCategorySelection = false;
  int _questionCount = 0; // 0 = Tự động nhận toàn bộ câu trong ảnh (tối đa 20)
  int _detectedOcrCount = 0;
  bool _isRecognizingOcr = false;
  bool _isGeneratingAi = false;
  String? _pickedImageName;
  String? _aiSource;
  String? _aiNotice;
  List<Question> _generatedQuestions = const [];
  final Set<int> _savedIndices = {};

  static const int _maxOcrTextLength = 10000;
  static const List<int> _countOptions = [0, 3, 5, 8, 10, 15, 20];

  static const List<String> _categories = [
    'Khối 1. Ngôn ngữ Dart',
    'Khối 2. Môi trường và công cụ',
    'Khối 3. Cách Flutter hoạt động',
    'Khối 4. Bố cục và cuộn',
    'Khối 5. Thiết kế và giao diện chung',
    'Khối 9. Điều hướng',
    'Khối 12. Quản lý trạng thái',
    'Khối 13. Dữ liệu và backend',
    'Khối 14. Kiến trúc ứng dụng',
    'Khối 16. Kiểm thử và gỡ lỗi',
    'Khối 17. Hiệu năng',
    'Khối 20. AI trong Flutter',
    'Tiếng Anh - Ngữ pháp (Grammar)',
    'Tiếng Anh - Từ vựng & Đọc hiểu',
  ];

  static const String _sampleOcrCode = '''
class CounterProvider extends ChangeNotifier {
  int _count = 0;
  int get count => _count;

  void increment() {
    _count++;
    notifyListeners();
  }
}
// Trong Widget:
// final counter = context.watch<CounterProvider>();
// PopScope(canPop: false, onPopInvokedWithResult: ...)
''';

  static const String _sampleOcrEnglish = '''
1. She _____ to school yesterday morning.
A. go   B. goes   C. went   D. going

2. They _____ in Ho Chi Minh City since 2020.
A. live   B. lived   C. have lived   D. living

3. If it rains tomorrow, we _____ at home.
A. stay   B. will stay   C. stayed   D. staying

4. He is very interested _____ learning Flutter and English.
A. on   B. in   C. at   D. for

5. This bridge _____ by engineers in 2022.
A. built   B. was built   C. is building   D. builds
''';

  @override
  void initState() {
    super.initState();
    _ocrTextController.addListener(_handleOcrTextChanged);
  }

  @override
  void dispose() {
    _ocrTextController.removeListener(_handleOcrTextChanged);
    _ocrTextController.dispose();
    super.dispose();
  }

  bool _isCountOptionExceeding(int option) =>
      _detectedOcrCount >= 2 && option > 0 && option > _detectedOcrCount;

  bool get _isCountExceedingDetected => _isCountOptionExceeding(_questionCount);

  void _handleOcrTextChanged() {
    final estimated =
        AIRepositoryImpl.estimateQuestionCountFromOcr(_ocrTextController.text);
    if (estimated != _detectedOcrCount && mounted) {
      setState(() => _detectedOcrCount = estimated);
    }
  }

  static bool _looksLikeFlutterOrDart(String text) {
    final dartKeywords = RegExp(
      r"\b(Widget|BuildContext|StatefulWidget|StatelessWidget|ChangeNotifier|setState|notifyListeners|Scaffold|MaterialApp|FutureBuilder|StreamBuilder|void\s+main)\b|import\s+'package:",
    );
    if (dartKeywords.hasMatch(text)) return true;
    final hasBraces = text.contains('{') && text.contains('}');
    final hasSemicolons = text.contains(';');
    return hasBraces && hasSemicolons;
  }

  String _detectCategoryForOcr(String text) {
    if (_looksLikeFlutterOrDart(text)) {
      return 'Khối 12. Quản lý trạng thái';
    }
    if (RegExp(r'[A-Za-z]{2,}').hasMatch(text)) {
      final hasExercisePattern =
          RegExp(r'_{2,}|\b[A-D]\.\s+|\?\s*$|\(\s*\)|^\s*\d+[.)]', multiLine: true)
              .hasMatch(text);
      return hasExercisePattern || text.length < 300
          ? 'Tiếng Anh - Ngữ pháp (Grammar)'
          : 'Tiếng Anh - Từ vựng & Đọc hiểu';
    }
    return _selectedCategory;
  }

  Future<void> _pickAndRecognizeImage(ImageSource source) async {
    if (kIsWeb) {
      _fillSampleOcr();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Trên trình duyệt Web đã nạp sẵn văn bản OCR mẫu để tạo câu hỏi AI.'),
        ),
      );
      return;
    }

    try {
      final picked = await _picker.pickImage(
        source: source,
        imageQuality: 88,
        maxWidth: 1920,
      );
      if (picked == null || !mounted) return;

      setState(() {
        _isRecognizingOcr = true;
        _pickedImageName = picked.name;
      });

      final inputImage = InputImage.fromFilePath(picked.path);
      final recognizer = TextRecognizer(script: TextRecognitionScript.latin);
      try {
        final recognized = await recognizer.processImage(inputImage);
        if (!mounted) return;
        final text = recognized.text.trim();
        var autoCategoryNote = '';
        setState(() {
          _ocrTextController.text = text.isEmpty ? _sampleOcrCode.trim() : text;
          if (text.isNotEmpty && !_hasManualCategorySelection) {
            final detected = _detectCategoryForOcr(text);
            if (detected != _selectedCategory) {
              _selectedCategory = detected;
              autoCategoryNote = ' • Đã chọn: $detected';
            }
          }
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              text.isEmpty
                  ? 'Ảnh không rõ chữ, đã nạp đoạn mã mẫu để bạn thử tính năng AI.'
                  : 'Đã trích xuất ${text.length} ký tự bằng Google ML Kit OCR$autoCategoryNote!',
            ),
          ),
        );
      } finally {
        await recognizer.close();
      }
    } catch (e) {
      if (!mounted) return;
      _fillSampleOcr();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Không mở được Camera/Ảnh, đã nạp sẵn đoạn code OCR mẫu.'),
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _isRecognizingOcr = false);
      }
    }
  }

  void _fillSampleOcr() {
    setState(() {
      _pickedImageName = 'slide_flutter_provider_sample.png';
      _ocrTextController.text = _sampleOcrCode.trim();
      _selectedCategory = 'Khối 12. Quản lý trạng thái';
      _hasManualCategorySelection = false;
    });
  }

  void _fillSampleEnglishOcr() {
    setState(() {
      _pickedImageName = 'english_grammar_5q_sample.png';
      _ocrTextController.text = _sampleOcrEnglish.trim();
      _selectedCategory = 'Tiếng Anh - Ngữ pháp (Grammar)';
      _hasManualCategorySelection = false;
    });
  }

  Future<void> _generateQuestionsWithAi() async {
    var text = _ocrTextController.text.trim();
    if (text.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Vui lòng chụp ảnh OCR hoặc bấm nạp dữ liệu mẫu trước.'),
        ),
      );
      return;
    }

    if (_isCountExceedingDetected) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            backgroundColor: Theme.of(context).colorScheme.error,
            content: Text(
              'Vượt mức $_detectedOcrCount câu trong đề! Vui lòng chọn "Tự động (Tất cả)" hoặc <= $_detectedOcrCount câu.',
            ),
          ),
        );
      return;
    }

    if (text.length > _maxOcrTextLength) {
      final originalLength = text.length;
      text = text.substring(0, _maxOcrTextLength);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Văn bản OCR dài $originalLength ký tự, đã rút gọn còn $_maxOcrTextLength ký tự đầu để gửi AI.',
          ),
        ),
      );
    }

    setState(() {
      _isGeneratingAi = true;
      _aiNotice = null;
      _generatedQuestions = const [];
      _savedIndices.clear();
    });

    try {
      final result = await context.read<AIProvider>().generateQuestionsFromOcr(
            ocrText: text,
            category: _selectedCategory,
            count: _questionCount,
          );
      if (!mounted) return;
      setState(() {
        _aiSource = result.source;
        _aiNotice = result.notice;
        _generatedQuestions = result.questions;
      });
    } finally {
      if (mounted) {
        setState(() => _isGeneratingAi = false);
      }
    }
  }

  Future<void> _saveSingleQuestion(int index) async {
    if (_savedIndices.contains(index)) return;
    final quizProvider = context.read<QuizProvider>();
    final practiceProvider = context.read<PracticeProvider>();
    final saved = await quizProvider.addCustomQuestion(_generatedQuestions[index]);
    await practiceProvider.loadQuestions(category: practiceProvider.selectedCategory);
    if (!mounted) return;
    setState(() {
      _savedIndices.add(index);
      final updated = [..._generatedQuestions];
      updated[index] = saved;
      _generatedQuestions = updated;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: Colors.green.shade700,
        content: Text(
          'Đã lưu câu hỏi #${saved.id} vào kho ôn tập (Tổng: ${quizProvider.totalBankCount} câu)!',
        ),
      ),
    );
  }

  Future<void> _saveAllQuestions() async {
    final quizProvider = context.read<QuizProvider>();
    final practiceProvider = context.read<PracticeProvider>();
    var addedCount = 0;
    final updated = [..._generatedQuestions];

    for (var i = 0; i < updated.length; i++) {
      if (_savedIndices.contains(i)) continue;
      final saved = await quizProvider.addCustomQuestion(updated[i]);
      updated[i] = saved;
      _savedIndices.add(i);
      addedCount++;
    }
    await practiceProvider.loadQuestions(category: practiceProvider.selectedCategory);
    if (!mounted) return;
    setState(() => _generatedQuestions = updated);

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: Colors.green.shade700,
        content: Text(
          'Đã lưu toàn bộ $addedCount câu hỏi AI vào SQLite (Tổng bộ đề: ${quizProvider.totalBankCount} câu)!',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: const Text('OCR & AI Tạo Câu Hỏi'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
        children: [
          // Bước 1: Chụp ảnh / Chọn ảnh OCR
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: colorScheme.primaryContainer,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Icon(
                          Icons.document_scanner_rounded,
                          color: colorScheme.primary,
                          size: 20,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Bước 1: Trích xuất chữ bằng Google ML Kit OCR',
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            Text(
                              'Chụp ảnh slide bài giảng, màn hình code hoặc đề bài giấy (chạy offline trên thiết bị)',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton.icon(
                          key: const Key('ocr_camera_button'),
                          onPressed: _isRecognizingOcr
                              ? null
                              : () => _pickAndRecognizeImage(ImageSource.camera),
                          icon: const Icon(Icons.camera_alt_rounded, size: 18),
                          label: const Text('Chụp ảnh'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: OutlinedButton.icon(
                          key: const Key('ocr_gallery_button'),
                          onPressed: _isRecognizingOcr
                              ? null
                              : () => _pickAndRecognizeImage(ImageSource.gallery),
                          icon: const Icon(Icons.photo_library_outlined, size: 18),
                          label: const Text('Chọn ảnh'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      TextButton.icon(
                        key: const Key('demo_ocr_sample_button'),
                        onPressed: _fillSampleOcr,
                        icon: const Icon(Icons.code_rounded, size: 18),
                        label: const Text('Mẫu code Flutter'),
                      ),
                      TextButton.icon(
                        key: const Key('demo_ocr_english_sample_button'),
                        onPressed: _fillSampleEnglishOcr,
                        icon: const Icon(Icons.translate_rounded, size: 18),
                        label: const Text('Mẫu đề Tiếng Anh (5 câu)'),
                      ),
                    ],
                  ),
                  if (_pickedImageName != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      'Nguồn OCR: $_pickedImageName',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: colorScheme.primary,
                      ),
                    ),
                  ],
                  const SizedBox(height: 8),
                  if (_isRecognizingOcr)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 16),
                      child: Center(child: CircularProgressIndicator()),
                    )
                  else
                    TextField(
                      key: const Key('ocr_extracted_text_input'),
                      controller: _ocrTextController,
                      maxLines: 6,
                      style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
                      decoration: InputDecoration(
                        labelText: 'Văn bản / Đoạn code trích xuất từ OCR (có thể chỉnh sửa)',
                        hintText: 'Nội dung sau khi quét ảnh bằng Google ML Kit sẽ hiện tại đây...',
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),

          // Bước 2: Gửi lên Server AI tạo câu hỏi trắc nghiệm song ngữ
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Bước 2: Gửi lên Gemini AI tạo câu hỏi song ngữ',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    key: ValueKey('ocr_category_$_selectedCategory'),
                    initialValue: _selectedCategory,
                    isExpanded: true,
                    decoration: InputDecoration(
                      labelText: 'Phân loại vào Khối kiến thức',
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    items: [
                      for (final cat in _categories)
                        DropdownMenuItem(
                          value: cat,
                          child: Text(cat, overflow: TextOverflow.ellipsis),
                        ),
                    ],
                    onChanged: (val) {
                      if (val != null) {
                        setState(() {
                          _selectedCategory = val;
                          _hasManualCategorySelection = true;
                        });
                      }
                    },
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Số lượng câu hỏi AI tạo:',
                    style: theme.textTheme.labelMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      for (final countOption in _countOptions)
                        Builder(
                          builder: (context) {
                            final isOverLimit = _isCountOptionExceeding(countOption);
                            final isSelected = _questionCount == countOption;
                            return ChoiceChip(
                              key: Key('ocr_count_chip_$countOption'),
                              label: Text(
                                countOption == 0 ? 'Tự động (Tất cả)' : '$countOption câu',
                                style: TextStyle(
                                  color: isOverLimit
                                      ? (isSelected
                                          ? colorScheme.onErrorContainer
                                          : colorScheme.outline)
                                      : null,
                                ),
                              ),
                              selected: isSelected,
                              selectedColor:
                                  isOverLimit ? colorScheme.errorContainer : null,
                              side: isOverLimit
                                  ? BorderSide(
                                      color: isSelected
                                          ? colorScheme.error
                                          : colorScheme.outlineVariant.withValues(alpha: 0.6),
                                    )
                                  : null,
                              onSelected: _isGeneratingAi
                                  ? null
                                  : (_) {
                                      setState(() => _questionCount = countOption);
                                      if (isOverLimit) {
                                        ScaffoldMessenger.of(context)
                                          ..hideCurrentSnackBar()
                                          ..showSnackBar(
                                            SnackBar(
                                              backgroundColor: colorScheme.error,
                                              content: Text(
                                                'Cảnh báo: Chọn $countOption câu đã vượt mức $_detectedOcrCount câu trong đề OCR! Chỉ chọn "Tự động (Tất cả)" hoặc ≤ $_detectedOcrCount câu.',
                                              ),
                                            ),
                                          );
                                      }
                                    },
                            );
                          },
                        ),
                    ],
                  ),
                  if (_isCountExceedingDetected) ...[
                    const SizedBox(height: 8),
                    Container(
                      key: const Key('ocr_count_exceeded_warning'),
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Colors.red.shade50,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: Colors.red.shade400),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(
                            Icons.warning_amber_rounded,
                            size: 19,
                            color: Colors.red.shade800,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Vượt mức số câu trong đề: OCR chỉ quét được $_detectedOcrCount câu nhưng bạn đang chọn $_questionCount câu. Chỉ lựa chọn "Tự động (Tất cả)" hoặc ≤ $_detectedOcrCount câu mới hợp lệ để tạo.',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: Colors.red.shade900,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ] else if (_detectedOcrCount >= 2 || _questionCount == 0) ...[
                    const SizedBox(height: 6),
                    Text(
                      _detectedOcrCount >= 2
                          ? (_questionCount == 0
                              ? 'Phát hiện khoảng $_detectedOcrCount câu hỏi trong văn bản OCR — AI sẽ trích xuất toàn bộ (hợp lệ: Tự động hoặc ≤ $_detectedOcrCount câu).'
                              : 'Hợp lệ: sẽ tạo $_questionCount / $_detectedOcrCount câu có trong đề OCR.')
                          : 'AI sẽ đọc toàn bộ văn bản OCR để trích xuất hết các câu có trong ảnh (hoặc tự tạo 4–8 câu từ đoạn văn/code).',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.primary,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    key: const Key('generate_ocr_questions_button'),
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFF0D9488),
                      foregroundColor: Colors.white,
                    ),
                    onPressed: (_isGeneratingAi || _isCountExceedingDetected)
                        ? null
                        : _generateQuestionsWithAi,
                    icon: _isGeneratingAi
                        ? const SizedBox.square(
                            dimension: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : Icon(
                            _isCountExceedingDetected
                                ? Icons.block_rounded
                                : Icons.auto_awesome_rounded,
                          ),
                    label: Text(
                      _isGeneratingAi
                          ? (_questionCount == 0
                              ? 'Gemini AI đang phân tích toàn bộ ảnh OCR...'
                              : 'Gemini AI đang biên soạn $_questionCount câu hỏi song ngữ...')
                          : _isCountExceedingDetected
                              ? 'Vượt mức $_detectedOcrCount câu trong đề — không thể tạo'
                              : (_questionCount == 0
                                  ? (_detectedOcrCount >= 2
                                      ? 'Tạo toàn bộ ~$_detectedOcrCount câu hỏi song ngữ bằng AI'
                                      : 'Tạo toàn bộ câu hỏi song ngữ từ ảnh bằng AI')
                                  : 'Tạo $_questionCount câu hỏi trắc nghiệm song ngữ bằng AI'),
                    ),
                  ),
                ],
              ),
            ),
          ),

          // Bước 3: Danh sách câu hỏi do AI sinh ra
          if (_generatedQuestions.isNotEmpty) ...[
            const SizedBox(height: 18),
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Kết quả AI (${_generatedQuestions.length} câu • ${_aiSource == 'gemini' ? 'Gemini AI thật' : 'Chế độ Demo'})',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                FilledButton.tonalIcon(
                  key: const Key('save_all_ocr_questions_button'),
                  onPressed: _savedIndices.length == _generatedQuestions.length
                      ? null
                      : _saveAllQuestions,
                  icon: const Icon(Icons.library_add_check_rounded, size: 18),
                  label: const Text('Lưu tất cả vào SQLite'),
                ),
              ],
            ),
            if (_aiNotice != null && _aiNotice!.trim().isNotEmpty) ...[
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.amber.shade50,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: Colors.amber.shade300),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.info_outline_rounded, size: 18, color: Colors.amber.shade900),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _aiNotice!,
                        style: TextStyle(fontSize: 12, color: Colors.amber.shade900),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 10),
            for (var i = 0; i < _generatedQuestions.length; i++)
              _buildGeneratedQuestionCard(context, index: i, q: _generatedQuestions[i]),
          ],
        ],
      ),
    );
  }

  Widget _buildGeneratedQuestionCard(
    BuildContext context, {
    required int index,
    required Question q,
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    final isSaved = _savedIndices.contains(index);
    final englishFirst =
        q.isEnglishSubject || AIRepositoryImpl.isEnglishCategory(_selectedCategory);
    final primaryQuestion = englishFirst
        ? q.content.resolve(AppLanguage.en)
        : q.content.resolve(AppLanguage.vi);
    final secondaryQuestion = englishFirst
        ? q.content.resolve(AppLanguage.vi)
        : q.content.resolve(AppLanguage.en);

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                    decoration: BoxDecoration(
                      color: colorScheme.secondaryContainer,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      'Câu ${index + 1}',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        color: colorScheme.onSecondaryContainer,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: colorScheme.primaryContainer,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        q.category,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: colorScheme.onPrimaryContainer,
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Tạo mã QR chia sẻ câu này',
                    icon: Icon(Icons.qr_code_2_rounded, color: colorScheme.primary),
                    onPressed: () => QrQuestionScreen.showShareSheet(context, q),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                primaryQuestion,
                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
              ),
              if (secondaryQuestion.isNotEmpty &&
                  secondaryQuestion != primaryQuestion) ...[
                const SizedBox(height: 3),
                Text(
                  secondaryQuestion,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontStyle: FontStyle.italic,
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
              const SizedBox(height: 10),
              for (var optIdx = 0; optIdx < q.options.length; optIdx++)
                Container(
                  margin: const EdgeInsets.only(bottom: 5),
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: optIdx == q.correctIndex
                        ? Colors.green.shade50
                        : Colors.grey.shade50,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: optIdx == q.correctIndex
                          ? Colors.green.shade500
                          : Colors.grey.shade300,
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        optIdx == q.correctIndex
                            ? Icons.check_circle_rounded
                            : Icons.circle_outlined,
                        size: 16,
                        color: optIdx == q.correctIndex
                            ? Colors.green.shade700
                            : Colors.grey,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '${String.fromCharCode(65 + optIdx)}. ${q.options[optIdx].resolve(AppLanguage.both, englishFirst: englishFirst)}',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: optIdx == q.correctIndex
                                ? FontWeight.w700
                                : FontWeight.w500,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              if (q.explanation != null) ...[
                const SizedBox(height: 6),
                Text(
                  '💡 ${q.explanation!.resolve(AppLanguage.both, englishFirst: englishFirst)}',
                  style: TextStyle(fontSize: 12, color: Colors.grey.shade800),
                ),
              ],
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton.tonalIcon(
                  onPressed: isSaved ? null : () => _saveSingleQuestion(index),
                  icon: Icon(
                    isSaved ? Icons.check_rounded : Icons.add_rounded,
                    size: 18,
                  ),
                  label: Text(isSaved ? 'Đã lưu (#${q.id})' : 'Lưu câu này vào bộ đề'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
