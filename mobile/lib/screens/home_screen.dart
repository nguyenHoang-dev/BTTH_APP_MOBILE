import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/config/app_config.dart';
import '../core/state/view_state.dart';
import '../models/exam_subject.dart';
import '../models/localized_text.dart';
import '../models/quiz_result.dart';
import '../providers/ai_provider.dart';
import '../providers/history_provider.dart';
import '../providers/quiz_provider.dart';
import '../providers/settings_provider.dart';
import 'ocr_question_screen.dart';
import 'practice_screen.dart';
import 'qr_question_screen.dart';
import 'quiz_screen.dart';
import 'widgets/state_views.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  @override
  void initState() {
    super.initState();
    // KHÔNG gọi dữ liệu trong build(): kích hoạt 1 lần sau frame đầu tiên.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      context.read<HistoryProvider>().load();
      context.read<QuizProvider>().loadSubjectCounts();
    });
  }

  Future<void> _openQuiz({bool onlyWrong = false, ExamSubject? subject}) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => QuizScreen(onlyWrong: onlyWrong, subject: subject),
      ),
    );
    if (mounted) context.read<HistoryProvider>().load(); // Làm mới thống kê.
  }

  Future<void> _openMockExamPicker() async {
    final subject = await showModalBottomSheet<ExamSubject>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => const _SubjectPickerSheet(),
    );
    if (subject == null || !mounted) return;
    await _openQuiz(subject: subject);
  }

  Future<void> _openPractice({String? initialCategory}) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PracticeScreen(initialCategory: initialCategory),
      ),
    );
    if (mounted) context.read<HistoryProvider>().load();
  }

  Future<void> _openQrScreen({int initialTabIndex = 0}) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => QrQuestionScreen(initialTabIndex: initialTabIndex),
      ),
    );
    if (!mounted) return;
    context.read<HistoryProvider>().load();
    context.read<QuizProvider>().loadSubjectCounts();
  }

  Future<void> _openOcrScreen() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => const OcrQuestionScreen(),
      ),
    );
    if (!mounted) return;
    context.read<HistoryProvider>().load();
    context.read<QuizProvider>().loadSubjectCounts();
  }

  Future<void> _showAiStudyPlanDialog(List<CategoryStat> stats) async {
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const Center(child: CircularProgressIndicator()),
    );

    final plan = await context.read<AIProvider>().generateStudyPlan(stats);
    if (!mounted) return;
    Navigator.of(context).pop(); // Đóng loading

    final sorted = [...stats]..sort((a, b) => a.accuracy.compareTo(b.accuracy));
    final weakestCategory = sorted.isNotEmpty ? sorted.first.category : null;

    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: Icon(
          Icons.psychology_alt_rounded,
          size: 36,
          color: Theme.of(ctx).colorScheme.primary,
        ),
        title: Text(
          plan.source == 'gemini'
              ? 'Lộ trình học cá nhân hóa (Gemini AI)'
              : 'Lộ trình học cá nhân hóa (Chế độ Demo)',
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Theme.of(ctx).colorScheme.primaryContainer.withValues(alpha: 0.45),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  plan.summary,
                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
                ),
              ),
              const SizedBox(height: 12),
              const Text(
                'Kế hoạch ôn tập đề xuất:',
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5),
              ),
              const SizedBox(height: 6),
              for (final step in plan.schedule)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(
                        Icons.check_circle_outline_rounded,
                        size: 17,
                        color: Color(0xFF0D9488),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          step,
                          style: const TextStyle(fontSize: 13, height: 1.35),
                        ),
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.amber.shade50,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: Colors.amber.shade300),
                ),
                child: Text(
                  '💡 Mẹo từ AI: ${plan.tip}',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: Colors.amber.shade900,
                  ),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Đóng'),
          ),
          if (weakestCategory != null)
            FilledButton.icon(
              onPressed: () {
                Navigator.pop(ctx);
                _openPractice(initialCategory: weakestCategory);
              },
              icon: const Icon(Icons.play_arrow_rounded, size: 18),
              label: const Text('Ôn khối yếu nhất ngay'),
            ),
        ],
      ),
    );
  }

  /// Hỏi xác nhận bằng AlertDialog rồi mới xóa (an toàn dữ liệu).
  Future<void> _confirmClearHistory() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: Icon(
          Icons.warning_amber_rounded,
          color: Theme.of(ctx).colorScheme.error,
          size: 36,
        ),
        title: const Text('Xóa lịch sử?'),
        content: const Text(
          'Toàn bộ lịch sử điểm, danh sách câu sai và thống kê theo khối '
          'sẽ bị xóa vĩnh viễn. Không thể hoàn tác.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Hủy'),
          ),
          FilledButton(
            key: const Key('confirm_clear_history'),
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Xóa'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;

    final error = await context.read<HistoryProvider>().clearHistory();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(error ?? 'Đã xóa lịch sử làm bài.')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsProvider>();
    final history = context.watch<HistoryProvider>();
    final canClear = !history.isClearing &&
        (history.totalAttempts > 0 || history.categoryStats.isNotEmpty);
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(7),
              decoration: BoxDecoration(
                color: theme.colorScheme.primaryContainer,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(
                Icons.translate_rounded,
                size: 20,
                color: theme.colorScheme.primary,
              ),
            ),
            const SizedBox(width: 10),
            const Expanded(
              child: Text(
                'Ôn tập song ngữ',
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        actions: [
          Container(
            margin: const EdgeInsets.symmetric(vertical: 10),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: settings.demoMode
                  ? Colors.amber.shade100
                  : Colors.green.shade100,
              borderRadius: BorderRadius.circular(20),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  settings.demoMode ? Icons.science_rounded : Icons.bolt_rounded,
                  size: 14,
                  color: settings.demoMode
                      ? Colors.amber.shade900
                      : Colors.green.shade800,
                ),
                const SizedBox(width: 4),
                Text(
                  settings.demoMode ? 'Demo AI' : 'Gemini AI',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: settings.demoMode
                        ? Colors.amber.shade900
                        : Colors.green.shade800,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            key: const Key('clear_history_button'),
            tooltip: 'Xóa lịch sử',
            icon: const Icon(Icons.delete_outline_rounded),
            onPressed: canClear ? _confirmClearHistory : null,
          ),
          if (settings.isLoggedIn)
            IconButton(
              key: const Key('logout_button'),
              tooltip: 'Đăng xuất',
              icon: const Icon(Icons.logout_rounded),
              onPressed: settings.logout,
            ),
          const SizedBox(width: 4),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 28),
        children: [
          _HeroBanner(settings: settings, history: history),
          const SizedBox(height: 12),
          _SettingsCard(settings: settings),
          const SizedBox(height: 12),
          FilledButton.icon(
            key: const Key('home_practice_button'),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF0D9488),
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            ),
            onPressed: () => _openPractice(),
            icon: const Icon(Icons.school_outlined),
            label: const Text('Luyện tập theo chủ đề (Xem đáp án tức thì)'),
          ),
          const SizedBox(height: 8),
          FilledButton.icon(
            key: const Key('mock_exam_button'),
            style: FilledButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            ),
            onPressed: _openMockExamPicker,
            icon: const Icon(Icons.play_arrow_rounded),
            label: const Text('Thi thử'),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            key: const Key('random_quiz_button'),
            style: OutlinedButton.styleFrom(
              backgroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            ),
            onPressed: () => _openQuiz(),
            icon: const Icon(Icons.shuffle_rounded),
            label: Text('Thi thử ngẫu nhiên (${AppConfig.questionsPerQuiz} câu)'),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              backgroundColor: history.wrongCount > 0
                  ? const Color(0xFFFFF7ED)
                  : Colors.white,
              foregroundColor: history.wrongCount > 0
                  ? const Color(0xFFC2410C)
                  : null,
              side: history.wrongCount > 0
                  ? const BorderSide(color: Color(0xFFFB923C), width: 1.2)
                  : null,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            ),
            onPressed: () => _openQuiz(onlyWrong: true),
            icon: const Icon(Icons.replay_rounded),
            label: Text('Ôn lại các câu đã làm sai (${history.wrongCount})'),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            key: const Key('home_qr_button'),
            style: OutlinedButton.styleFrom(
              backgroundColor: const Color(0xFFEEF2FF),
              foregroundColor: const Color(0xFF4338CA),
              side: const BorderSide(color: Color(0xFF818CF8), width: 1.2),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            ),
            onPressed: () => _openQrScreen(),
            icon: const Icon(Icons.qr_code_scanner_rounded),
            label: const Text('Quét & Chia sẻ mã QR câu hỏi trắc nghiệm'),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            key: const Key('home_ocr_button'),
            style: OutlinedButton.styleFrom(
              backgroundColor: const Color(0xFFF0FDFA),
              foregroundColor: const Color(0xFF0F766E),
              side: const BorderSide(color: Color(0xFF2DD4BF), width: 1.2),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            ),
            onPressed: _openOcrScreen,
            icon: const Icon(Icons.document_scanner_rounded),
            label: const Text('Chụp ảnh OCR tạo câu hỏi bằng Gemini AI'),
          ),
          const SizedBox(height: 14),
          _QuickCategoryStrip(onSelectCategory: (cat) => _openPractice(initialCategory: cat)),
          const SizedBox(height: 20),
          if (history.categoryStats.isNotEmpty) ...[
            _AdaptiveStudyPlanCard(
              stats: history.categoryStats,
              onPracticeCategory: (cat) => _openPractice(initialCategory: cat),
              onGenerateAiStudyPlan: () => _showAiStudyPlanDialog(history.categoryStats),
            ),
            const SizedBox(height: 18),
            _SectionHeader(
              icon: Icons.pie_chart_outline_rounded,
              title: 'Tỷ lệ đúng theo khối kiến thức',
              subtitle: 'Theo dõi tiến độ nắm vững từng mảng chuyên đề',
            ),
            const SizedBox(height: 10),
            _CategoryStatsCard(stats: history.categoryStats),
            const SizedBox(height: 22),
          ],
          _SectionHeader(
            icon: Icons.insights_rounded,
            title: 'Thống kê',
            subtitle: 'Lịch sử các lượt thi và điểm số chi tiết',
          ),
          const SizedBox(height: 10),
          const SizedBox(height: 360, child: _HistorySection()),
        ],
      ),
    );
  }
}

class _HeroBanner extends StatelessWidget {
  const _HeroBanner({required this.settings, required this.history});

  final SettingsProvider settings;
  final HistoryProvider history;

  @override
  Widget build(BuildContext context) {
    final bankCount = context.select<QuizProvider, int>((q) => q.totalBankCount);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        gradient: const LinearGradient(
          colors: [Color(0xFF4338CA), Color(0xFF6366F1), Color(0xFF7C3AED)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF4F46E5).withValues(alpha: 0.22),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.auto_awesome, size: 15, color: Colors.amberAccent),
              const SizedBox(width: 6),
              const Expanded(
                child: Text(
                  'Hệ thống Ôn tập Trắc nghiệm Song ngữ',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 15.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              Text(
                settings.language.label,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.9),
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (settings.studentName.isNotEmpty) ...[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.person_rounded, size: 15, color: Colors.white),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      settings.studentId.isNotEmpty
                          ? 'Học viên: ${settings.studentName} (${settings.studentId})'
                          : 'Học viên: ${settings.studentName}',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
          ],
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              _HeroBadge(
                icon: Icons.library_books_rounded,
                label: '$bankCount câu hỏi',
              ),
              const _HeroBadge(
                icon: Icons.category_rounded,
                label: '20 khối kiến thức',
              ),
              _HeroBadge(
                icon: Icons.history_edu_rounded,
                label: '${history.totalAttempts} lượt đã thi',
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _HeroBadge extends StatelessWidget {
  const _HeroBadge({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.18),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.white.withValues(alpha: 0.16)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: Colors.white),
          const SizedBox(width: 5),
          Text(
            label,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({
    required this.icon,
    required this.title,
    this.subtitle,
  });

  final IconData icon;
  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Container(
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(
            color: theme.colorScheme.primaryContainer.withValues(alpha: 0.7),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Icon(icon, size: 18, color: theme.colorScheme.primary),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              if (subtitle != null)
                Text(
                  subtitle!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _QuickCategoryStrip extends StatelessWidget {
  const _QuickCategoryStrip({required this.onSelectCategory});

  final ValueChanged<String?> onSelectCategory;

  static const List<({String id, String label, IconData icon, Color color})> _items = [
    (id: 'Khối 1. Ngôn ngữ Dart', label: 'Khối 1. Dart', icon: Icons.code_rounded, color: Color(0xFFD97706)),
    (id: 'Khối 3. Cách Flutter hoạt động', label: 'Khối 3. Flutter Core', icon: Icons.widgets_rounded, color: Color(0xFF0284C7)),
    (id: 'Khối 4. Bố cục và cuộn', label: 'Khối 4. Bố cục', icon: Icons.dashboard_customize_rounded, color: Color(0xFF4F46E5)),
    (id: 'Khối 9. Điều hướng', label: 'Khối 9. Điều hướng', icon: Icons.alt_route_rounded, color: Color(0xFF0D9488)),
    (id: 'Khối 12. Quản lý trạng thái', label: 'Khối 12. State', icon: Icons.sync_alt_rounded, color: Color(0xFF7C3AED)),
    (id: 'Khối 13. Dữ liệu và backend', label: 'Khối 13. Backend', icon: Icons.cloud_sync_rounded, color: Color(0xFF2563EB)),
    (id: 'Khối 16. Kiểm thử và gỡ lỗi', label: 'Khối 16. Kiểm thử', icon: Icons.fact_check_rounded, color: Color(0xFF16A34A)),
    (id: 'Khối 20. AI trong Flutter', label: 'Khối 20. AI Flutter', icon: Icons.auto_awesome_rounded, color: Color(0xFFDB2777)),
  ];

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.flash_on_rounded,
                  size: 16,
                  color: Theme.of(context).colorScheme.primary,
                ),
                const SizedBox(width: 6),
                Text(
                  'Luyện nhanh theo chuyên đề',
                  style: Theme.of(context).textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final item in _items)
                  ActionChip(
                    avatar: Icon(item.icon, size: 16, color: item.color),
                    label: Text(
                      item.label,
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        color: item.color,
                        fontSize: 12.5,
                      ),
                    ),
                    backgroundColor: item.color.withValues(alpha: 0.08),
                    side: BorderSide(color: item.color.withValues(alpha: 0.25)),
                    onPressed: () => onSelectCategory(item.id),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _SubjectPickerSheet extends StatelessWidget {
  const _SubjectPickerSheet();

  static IconData _iconFor(String subjectId) => switch (subjectId) {
        'grammar' => Icons.spellcheck_rounded,
        'vocabulary' => Icons.menu_book_rounded,
        'flutter_network' => Icons.developer_mode_rounded,
        _ => Icons.quiz_outlined,
      };

  static Color _colorFor(String subjectId) => switch (subjectId) {
        'grammar' => const Color(0xFF4F46E5),
        'vocabulary' => const Color(0xFF0D9488),
        'flutter_network' => const Color(0xFF0284C7),
        _ => const Color(0xFF6366F1),
      };

  static String _subtitleFor(ExamSubject subject, int? count) {
    final categories = subject.categories.join(', ');
    if (count == null) return 'Phạm vi: $categories';
    return '$count câu  •  $categories';
  }

  @override
  Widget build(BuildContext context) {
    final lang = context.watch<SettingsProvider>().language;
    final quiz = context.watch<QuizProvider>();
    final counts = quiz.subjectCounts;
    final theme = Theme.of(context);

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.primaryContainer,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    Icons.assignment_turned_in_rounded,
                    color: theme.colorScheme.primary,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Chọn môn thi thử',
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Chọn 1 trong 3 môn. Đề chỉ gồm câu hỏi của môn đó và đảo thứ tự mỗi lần thi.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            for (final subject in quiz.subjects)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Card(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                    side: BorderSide(
                      color: _colorFor(subject.id).withValues(alpha: 0.28),
                    ),
                  ),
                  child: ListTile(
                    key: Key('subject_${subject.id}'),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 6,
                    ),
                    leading: CircleAvatar(
                      backgroundColor: _colorFor(subject.id).withValues(alpha: 0.12),
                      foregroundColor: _colorFor(subject.id),
                      child: Icon(_iconFor(subject.id)),
                    ),
                    title: Text(
                      subject.name.resolve(lang),
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(_subtitleFor(subject, counts[subject.id])),
                        if (subject.blockSummary.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Text(
                              subject.blockSummary,
                              style: TextStyle(
                                fontSize: 11.5,
                                color: _colorFor(subject.id),
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                      ],
                    ),
                    trailing: Container(
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        color: _colorFor(subject.id).withValues(alpha: 0.1),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        Icons.chevron_right_rounded,
                        color: _colorFor(subject.id),
                      ),
                    ),
                    onTap: () => Navigator.of(context).pop(subject),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _SettingsCard extends StatelessWidget {
  const _SettingsCard({required this.settings});
  final SettingsProvider settings;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              secondary: Container(
                padding: const EdgeInsets.all(7),
                decoration: BoxDecoration(
                  color: settings.demoMode
                      ? Colors.amber.shade50
                      : theme.colorScheme.primaryContainer.withValues(alpha: 0.6),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  settings.demoMode
                      ? Icons.science_outlined
                      : Icons.auto_awesome_rounded,
                  size: 20,
                  color: settings.demoMode
                      ? Colors.amber.shade800
                      : theme.colorScheme.primary,
                ),
              ),
              title: const Text(
                'Chế độ Demo AI',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
              subtitle: const Text(
                'Dùng dữ liệu giả lập, không cần mạng/API key',
                style: TextStyle(fontSize: 12),
              ),
              value: settings.demoMode,
              onChanged: settings.setDemoMode,
            ),
            const SizedBox(height: 6),
            SegmentedButton<AppLanguage>(
              segments: [
                for (final l in AppLanguage.values)
                  ButtonSegment(value: l, label: Text(l.label)),
              ],
              selected: {settings.language},
              onSelectionChanged: (s) => settings.setLanguage(s.first),
            ),
          ],
        ),
      ),
    );
  }
}

/// Mỗi khối kiến thức 1 dòng: tên khối, đúng/tổng (%), thanh tiến độ.
class _CategoryStatsCard extends StatelessWidget {
  const _CategoryStatsCard({required this.stats});
  final List<CategoryStat> stats;

  static Color _barColor(double accuracy) {
    if (accuracy >= 0.8) return const Color(0xFF16A34A);
    if (accuracy >= 0.5) return const Color(0xFF4F46E5);
    return const Color(0xFFEA580C);
  }

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          children: [
            for (final s in stats)
              Padding(
                key: Key('category_stat_${s.category}'),
                padding: const EdgeInsets.symmetric(vertical: 7),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(
                            color: _barColor(s.accuracy),
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            s.category,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                        ),
                        Text(
                          '${s.correct}/${s.total} '
                          '(${(s.accuracy * 100).toStringAsFixed(0)}%)',
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            color: _barColor(s.accuracy),
                            fontSize: 13,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    LinearProgressIndicator(
                      value: s.accuracy,
                      minHeight: 8,
                      color: _barColor(s.accuracy),
                      backgroundColor: _barColor(s.accuracy).withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _HistorySection extends StatelessWidget {
  const _HistorySection();

  @override
  Widget build(BuildContext context) {
    final history = context.watch<HistoryProvider>();

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: switch (history.state) {
          IdleState() || LoadingState() =>
            const LoadingView(message: 'Đang tải lịch sử...'),
          ErrorState(:final message) =>
            ErrorView(message: message, onRetry: history.load),
          EmptyState(:final message) => EmptyView(message: message),
          SuccessState(:final data) =>
            _HistoryList(history: history, results: data),
        },
      ),
    );
  }
}

class _HistoryList extends StatelessWidget {
  const _HistoryList({required this.history, required this.results});
  final HistoryProvider history;
  final List<QuizResult> results;

  static Color _scoreColor(double score10) {
    if (score10 >= 8.0) return const Color(0xFF16A34A);
    if (score10 >= 5.0) return const Color(0xFF4F46E5);
    return const Color(0xFFDC2626);
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceAround,
          children: [
            _Stat(
              label: 'Số lượt',
              value: '${history.totalAttempts}',
              icon: Icons.fact_check_outlined,
              color: const Color(0xFF4F46E5),
            ),
            _Stat(
              label: 'Điểm TB',
              value: history.averageScore.toStringAsFixed(1),
              icon: Icons.trending_up_rounded,
              color: const Color(0xFF0D9488),
            ),
            _Stat(
              label: 'Cao nhất',
              value: history.bestScore.toStringAsFixed(1),
              icon: Icons.emoji_events_outlined,
              color: const Color(0xFFD97706),
            ),
          ],
        ),
        const Divider(height: 20),
        Expanded(
          child: ListView.separated(
            itemCount: results.length,
            separatorBuilder: (_, _) => const SizedBox(height: 6),
            itemBuilder: (_, i) {
              final r = results[i];
              final color = _scoreColor(r.score10);
              return Container(
                decoration: BoxDecoration(
                  color: const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: ListTile(
                  dense: true,
                  leading: CircleAvatar(
                    backgroundColor: color.withValues(alpha: 0.14),
                    foregroundColor: color,
                    child: Text(
                      r.score10.toStringAsFixed(0),
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                  ),
                  title: Text(
                    '${r.correctCount}/${r.totalQuestions} câu đúng',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  subtitle: Text(_formatDate(r.takenAt)),
                  trailing: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      '${r.duration.inMinutes}p${r.duration.inSeconds % 60}s',
                      style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 12,
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  static String _formatDate(DateTime d) =>
      '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year} '
      '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
}

class _Stat extends StatelessWidget {
  const _Stat({
    required this.label,
    required this.value,
    required this.icon,
    required this.color,
  });
  final String label;
  final String value;
  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 16, color: color),
            const SizedBox(width: 4),
            Text(
              value,
              style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.w800,
                color: color,
              ),
            ),
          ],
        ),
        const SizedBox(height: 2),
        Text(
          label,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}

/// Thẻ Biểu đồ cột fl_chart 20 khối kiến thức & Gợi ý lộ trình ôn tập khắc phục điểm yếu (STT 5 & STT 6).
class _AdaptiveStudyPlanCard extends StatelessWidget {
  const _AdaptiveStudyPlanCard({
    required this.stats,
    required this.onPracticeCategory,
    required this.onGenerateAiStudyPlan,
  });

  final List<CategoryStat> stats;
  final ValueChanged<String> onPracticeCategory;
  final VoidCallback onGenerateAiStudyPlan;

  static Color _barColor(double accuracy) {
    if (accuracy >= 0.8) return const Color(0xFF16A34A);
    if (accuracy >= 0.5) return const Color(0xFFD97706);
    return const Color(0xFFDC2626);
  }

  static String _shortBlockLabel(String category, int index) {
    final match = RegExp(r'Khối\s*(\d+)', caseSensitive: false).firstMatch(category);
    if (match != null) return 'K${match.group(1)}';
    final short = category.trim();
    if (short.length <= 4) return short;
    return 'K${index + 1}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    var strongCount = 0;
    var mediumCount = 0;
    var weakCount = 0;
    for (final s in stats) {
      if (s.accuracy >= 0.8) {
        strongCount++;
      } else if (s.accuracy >= 0.5) {
        mediumCount++;
      } else {
        weakCount++;
      }
    }

    final sortedByWeakest = [...stats]
      ..sort((a, b) => a.accuracy.compareTo(b.accuracy));
    final weakestList = sortedByWeakest
        .where((s) => s.accuracy < 0.75)
        .take(3)
        .toList(growable: false);
    final topTarget =
        weakestList.isNotEmpty ? weakestList.first : sortedByWeakest.first;
    final chartItems = stats.take(20).toList(growable: false);

    return Card(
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
                    Icons.bar_chart_rounded,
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
                        'Biểu đồ năng lực (fl_chart) & Lộ trình AI',
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      Text(
                        'Trực quan hóa tỷ lệ đúng trên ${stats.length} khối kiến thức',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            // Biểu đồ cột tương tác fl_chart (STT 5 trong Kế hoạch 8.8)
            SizedBox(
              height: 180,
              child: BarChart(
                BarChartData(
                  maxY: 100,
                  minY: 0,
                  gridData: FlGridData(
                    show: true,
                    drawVerticalLine: false,
                    horizontalInterval: 25,
                    getDrawingHorizontalLine: (value) => FlLine(
                      color: Colors.grey.withValues(alpha: 0.2),
                      strokeWidth: 1,
                    ),
                  ),
                  borderData: FlBorderData(show: false),
                  barTouchData: BarTouchData(
                    enabled: true,
                    touchTooltipData: BarTouchTooltipData(
                      getTooltipItem: (group, groupIndex, rod, rodIndex) {
                        final stat = chartItems[group.x];
                        return BarTooltipItem(
                          '${stat.category}\n${rod.toY.round()}% (${stat.correct}/${stat.total})',
                          const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w700,
                            fontSize: 11.5,
                          ),
                        );
                      },
                    ),
                  ),
                  titlesData: FlTitlesData(
                    topTitles: const AxisTitles(
                      sideTitles: SideTitles(showTitles: false),
                    ),
                    rightTitles: const AxisTitles(
                      sideTitles: SideTitles(showTitles: false),
                    ),
                    leftTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        reservedSize: 34,
                        interval: 50,
                        getTitlesWidget: (value, meta) => Text(
                          '${value.toInt()}%',
                          style: const TextStyle(
                            fontSize: 10,
                            color: Colors.grey,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                    bottomTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        reservedSize: 24,
                        getTitlesWidget: (value, meta) {
                          final idx = value.toInt();
                          if (idx < 0 || idx >= chartItems.length) {
                            return const SizedBox.shrink();
                          }
                          return Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: Text(
                              _shortBlockLabel(chartItems[idx].category, idx),
                              style: const TextStyle(
                                fontSize: 9.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                  barGroups: [
                    for (var i = 0; i < chartItems.length; i++)
                      BarChartGroupData(
                        x: i,
                        barRods: [
                          BarChartRodData(
                            toY: (chartItems[i].accuracy * 100).clamp(4, 100),
                            width: chartItems.length > 12 ? 8 : 14,
                            color: _barColor(chartItems[i].accuracy),
                            borderRadius: const BorderRadius.vertical(
                              top: Radius.circular(4),
                            ),
                            backDrawRodData: BackgroundBarChartRodData(
                              show: true,
                              toY: 100,
                              color: Colors.grey.withValues(alpha: 0.1),
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 12,
              runSpacing: 4,
              children: [
                _LegendDot(
                  color: const Color(0xFF16A34A),
                  label: 'Vững (≥80%): $strongCount khối',
                ),
                _LegendDot(
                  color: const Color(0xFFD97706),
                  label: 'Khá (50-79%): $mediumCount khối',
                ),
                _LegendDot(
                  color: const Color(0xFFDC2626),
                  label: 'Cần ôn (<50%): $weakCount khối',
                ),
              ],
            ),
            const Divider(height: 22),
            if (weakestList.isNotEmpty) ...[
              Text(
                'Thứ tự ưu tiên cần củng cố:',
                style: theme.textTheme.labelMedium?.copyWith(
                  fontWeight: FontWeight.w800,
                  color: const Color(0xFFB45309),
                ),
              ),
              const SizedBox(height: 6),
              for (var i = 0; i < weakestList.length; i++)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Row(
                    children: [
                      Text(
                        '${i + 1}. ',
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 12.5,
                        ),
                      ),
                      Expanded(
                        child: Text(
                          weakestList[i].category,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      Text(
                        '${(weakestList[i].accuracy * 100).round()}% (${weakestList[i].correct}/${weakestList[i].total})',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFFDC2626),
                        ),
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: 8),
            ],
            FilledButton.icon(
              key: const Key('ai_study_plan_button'),
              onPressed: onGenerateAiStudyPlan,
              icon: const Icon(Icons.auto_awesome_rounded, size: 18),
              label: const Text('Phân tích Lộ trình học cá nhân hóa bằng AI'),
            ),
            const SizedBox(height: 8),
            FilledButton.tonalIcon(
              key: const Key('adaptive_study_button'),
              onPressed: () => onPracticeCategory(topTarget.category),
              icon: const Icon(Icons.bolt_rounded, size: 18),
              label: Text(
                'Ôn tập khắc phục ngay: ${topTarget.category}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LegendDot extends StatelessWidget {
  const _LegendDot({required this.color, required this.label});

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 9,
          height: 9,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 5),
        Text(
          label,
          style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600),
        ),
      ],
    );
  }
}
