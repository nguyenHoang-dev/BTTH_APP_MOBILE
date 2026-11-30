import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../models/localized_text.dart';
import '../models/mock_interview.dart';
import '../models/quiz_result.dart';
import '../providers/ai_provider.dart';
import '../providers/mock_interview_provider.dart';
import '../providers/settings_provider.dart';
import '../repositories/ai_repository.dart';
import '../repositories/demo_ai_repository.dart';

/// Màn hình Trợ lý luyện phỏng vấn sâu theo từng câu hỏi (AI Mock Interviewer - Chat).
/// Mỗi lượt: AI đặt 1 câu hỏi tình huống -> người dùng trả lời -> AI chấm điểm & gợi ý diễn đạt chuẩn Việt/Anh
/// -> người dùng có thể bấm "Hỏi thêm 1 câu tiếp" để luyện sâu hơn.
class MockInterviewScreen extends StatefulWidget {
  const MockInterviewScreen({super.key});

  static MockInterviewGateway _resolveGateway(BuildContext context) {
    try {
      return context.read<AIProvider>().interviewGateway;
    } catch (_) {
      return DemoAIRepository();
    }
  }

  static Future<void> open(
    BuildContext context, {
    required UserAnswer answer,
    MockInterviewGateway? gateway,
  }) {
    final resolvedGateway = gateway ?? _resolveGateway(context);
    return Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ChangeNotifierProvider(
          create: (_) => MockInterviewProvider(
            gateway: resolvedGateway,
            sourceAnswer: answer,
          ),
          child: const MockInterviewScreen(),
        ),
      ),
    );
  }

  @override
  State<MockInterviewScreen> createState() => _MockInterviewScreenState();
}

class _MockInterviewScreenState extends State<MockInterviewScreen> {
  final TextEditingController _answerController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  final Set<int> _expandedHintRounds = {};
  bool _showFullContext = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final lang = context.read<SettingsProvider>().language;
      context.read<MockInterviewProvider>().start(language: lang);
    });
  }

  @override
  void dispose() {
    _answerController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;
      _scrollController.animateTo(
        _scrollController.position.maxScrollExtent,
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOut,
      );
    });
  }

  Future<void> _sendAnswer() async {
    final text = _answerController.text.trim();
    if (text.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Hãy nhập câu trả lời trước khi gửi cho AI chấm nhé.')),
      );
      return;
    }
    final lang = context.read<SettingsProvider>().language;
    _answerController.clear();
    _scrollToBottom();
    await context.read<MockInterviewProvider>().submitAnswer(text, language: lang);
    _scrollToBottom();
  }

  Future<void> _requestNextQuestion() async {
    final lang = context.read<SettingsProvider>().language;
    _scrollToBottom();
    await context.read<MockInterviewProvider>().generateNextQuestion(language: lang);
    _scrollToBottom();
  }

  Future<void> _copyText(String label, String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Đã sao chép $label.')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<MockInterviewProvider>();
    final lang = context.watch<SettingsProvider>().language;
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    final completedEvaluations = provider.rounds
        .map((r) => r.evaluation)
        .whereType<InterviewEvaluation>()
        .toList(growable: false);
    final avgScore = completedEvaluations.isEmpty
        ? null
        : completedEvaluations.map((e) => e.score).reduce((a, b) => a + b) /
            completedEvaluations.length;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Phỏng vấn sâu AI'),
        actions: [
          if (avgScore != null)
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    color: Colors.teal.shade50,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: Colors.teal.shade300),
                  ),
                  child: Text(
                    'TB: ${avgScore.toStringAsFixed(1)}/10 (${completedEvaluations.length} câu)',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: Colors.teal.shade900,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
      body: Column(
        children: [
          _buildContextBanner(context, provider, lang),
          Expanded(
            child: ListView(
              controller: _scrollController,
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 18),
              children: [
                if (provider.rounds.isEmpty && provider.isAskingQuestion)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 36),
                    child: Column(
                      children: [
                        CircularProgressIndicator(),
                        SizedBox(height: 12),
                        Text('Nhà tuyển dụng AI đang chuẩn bị câu hỏi mở rộng #1...'),
                      ],
                    ),
                  )
                else if (provider.rounds.isEmpty && provider.loadError != null)
                  _buildInitialErrorCard(context, provider, lang)
                else ...[
                  for (final item in provider.rounds)
                    _buildRoundSection(context, provider: provider, item: item, lang: lang),
                  if (provider.rounds.isNotEmpty && provider.isAskingQuestion)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const SizedBox.square(
                            dimension: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                          const SizedBox(width: 10),
                          Text(
                            'AI đang tạo câu hỏi phỏng vấn #${provider.rounds.length + 1}...',
                            style: TextStyle(
                              fontSize: 13,
                              color: colorScheme.onSurfaceVariant,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  if (provider.rounds.isNotEmpty && provider.loadError != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                        provider.loadError!,
                        style: TextStyle(color: colorScheme.error, fontSize: 13),
                        textAlign: TextAlign.center,
                      ),
                    ),
                ],
              ],
            ),
          ),
          _buildBottomBar(context, provider),
        ],
      ),
    );
  }

  Widget _buildContextBanner(
    BuildContext context,
    MockInterviewProvider provider,
    AppLanguage lang,
  ) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final answer = provider.sourceAnswer;
    final q = answer.question;
    final questionText = q.content.resolve(lang, englishFirst: q.isEnglishSubject);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border(
          bottom: BorderSide(color: colorScheme.outlineVariant.withValues(alpha: 0.5)),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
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
              const SizedBox(width: 8),
              Icon(
                answer.isCorrect ? Icons.check_circle : Icons.info_outline,
                size: 16,
                color: answer.isCorrect ? Colors.green.shade700 : Colors.amber.shade800,
              ),
              const SizedBox(width: 4),
              Text(
                answer.isCorrect ? 'Vừa chọn đúng' : 'Vừa chọn chưa đúng',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: answer.isCorrect ? Colors.green.shade800 : Colors.amber.shade900,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          InkWell(
            onTap: () => setState(() => _showFullContext = !_showFullContext),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text(
                    questionText,
                    maxLines: _showFullContext ? 10 : 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                  ),
                ),
                Icon(
                  _showFullContext ? Icons.expand_less : Icons.expand_more,
                  size: 18,
                  color: colorScheme.onSurfaceVariant,
                ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                Text(
                  'Cấp độ:',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(width: 6),
                for (final lvl in InterviewLevel.values) ...[
                  ChoiceChip(
                    key: Key('interview_level_${lvl.code}'),
                    label: Text(lvl.label, style: const TextStyle(fontSize: 11.5)),
                    visualDensity: VisualDensity.compact,
                    selected: provider.level == lvl,
                    onSelected: (_) => provider.setLevel(lvl),
                  ),
                  const SizedBox(width: 6),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildInitialErrorCard(
    BuildContext context,
    MockInterviewProvider provider,
    AppLanguage lang,
  ) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          children: [
            Icon(Icons.error_outline, color: Theme.of(context).colorScheme.error, size: 36),
            const SizedBox(height: 10),
            Text(provider.loadError ?? 'Có lỗi xảy ra.', textAlign: TextAlign.center),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: () => provider.generateNextQuestion(language: lang),
              icon: const Icon(Icons.refresh),
              label: const Text('Thử lại'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRoundSection(
    BuildContext context, {
    required MockInterviewProvider provider,
    required InterviewRoundItem item,
    required AppLanguage lang,
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    final prompt = item.prompt;
    final showHint = _expandedHintRounds.contains(item.round);
    final notice = item.evaluation?.notice ?? prompt.notice;

    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (notice != null && notice.trim().isNotEmpty) ...[
            _buildNoticeBanner(notice),
            const SizedBox(height: 8),
          ],

          // Card câu hỏi từ AI Nhà tuyển dụng
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      CircleAvatar(
                        radius: 14,
                        backgroundColor: colorScheme.primaryContainer,
                        child: Icon(
                          Icons.record_voice_over_rounded,
                          size: 16,
                          color: colorScheme.primary,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Câu phỏng vấn #${item.round} • ${prompt.focusTopic}',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w800,
                            color: colorScheme.primary,
                          ),
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                        decoration: BoxDecoration(
                          color: prompt.isDemo ? Colors.orange.shade50 : Colors.teal.shade50,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          prompt.isDemo ? 'Demo' : 'Gemini AI',
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            color: prompt.isDemo ? Colors.orange.shade900 : Colors.teal.shade900,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (prompt.interviewerGreeting.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(
                      prompt.interviewerGreeting,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontStyle: FontStyle.italic,
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                  const SizedBox(height: 8),
                  Text(
                    prompt.interviewQuestion,
                    key: Key('interview_question_${item.round}'),
                    style: const TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                      height: 1.38,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      if (prompt.hintKeywords.isNotEmpty)
                        TextButton.icon(
                          key: Key('toggle_hint_${item.round}'),
                          style: TextButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                          ),
                          onPressed: () {
                            setState(() {
                              if (showHint) {
                                _expandedHintRounds.remove(item.round);
                              } else {
                                _expandedHintRounds.add(item.round);
                              }
                            });
                          },
                          icon: const Icon(Icons.lightbulb_outline_rounded, size: 16),
                          label: Text(showHint ? 'Ẩn gợi ý' : 'Gợi ý từ khóa'),
                        ),
                      const Spacer(),
                      if (!item.isCompleted &&
                          !item.isEvaluating &&
                          !provider.isAskingQuestion &&
                          item.round == provider.currentRound?.round)
                        TextButton.icon(
                          key: Key('regenerate_interview_${item.round}'),
                          style: TextButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                          ),
                          onPressed: () =>
                              provider.regenerateCurrentUnanswered(language: lang),
                          icon: const Icon(Icons.refresh_rounded, size: 16),
                          label: const Text('Đổi câu khác'),
                        ),
                    ],
                  ),
                  if (showHint && prompt.hintKeywords.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final kw in prompt.hintKeywords)
                          Chip(
                            visualDensity: VisualDensity.compact,
                            backgroundColor: Colors.amber.shade50,
                            side: BorderSide(color: Colors.amber.shade300),
                            label: Text(kw, style: const TextStyle(fontSize: 12)),
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),

          // Bong bóng câu trả lời của sinh viên
          if (item.userAnswer != null) ...[
            const SizedBox(height: 10),
            Align(
              alignment: Alignment.centerRight,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: MediaQuery.sizeOf(context).width * 0.86,
                ),
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: colorScheme.primaryContainer,
                    borderRadius: const BorderRadius.only(
                      topLeft: Radius.circular(14),
                      topRight: Radius.circular(14),
                      bottomLeft: Radius.circular(14),
                      bottomRight: Radius.circular(4),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Bạn trả lời:',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: colorScheme.primary,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        item.userAnswer!,
                        style: TextStyle(
                          fontSize: 13.5,
                          color: colorScheme.onPrimaryContainer,
                          height: 1.35,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],

          // Trạng thái đang chấm
          if (item.isEvaluating) ...[
            const SizedBox(height: 10),
            Card(
              color: Colors.teal.shade50,
              child: const Padding(
                padding: EdgeInsets.all(14),
                child: Row(
                  children: [
                    SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        'AI đang chấm điểm và gợi ý cách diễn đạt chuẩn phỏng vấn...',
                        style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],

          // Lỗi chấm điểm (nếu có)
          if (item.errorMessage != null && !item.isEvaluating) ...[
            const SizedBox(height: 10),
            Card(
              color: Colors.red.shade50,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Row(
                  children: [
                    Icon(Icons.error_outline, color: Colors.red.shade700),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        item.errorMessage!,
                        style: TextStyle(fontSize: 12.5, color: Colors.red.shade900),
                      ),
                    ),
                    TextButton(
                      onPressed: item.userAnswer == null
                          ? null
                          : () => provider.submitAnswer(item.userAnswer!, language: lang),
                      child: const Text('Chấm lại'),
                    ),
                  ],
                ),
              ),
            ),
          ],

          // Thẻ chấm điểm & gợi ý diễn đạt chuẩn Việt - Anh
          if (item.evaluation != null) ...[
            const SizedBox(height: 10),
            _buildEvaluationCard(context, round: item.round, eval: item.evaluation!),
          ],
        ],
      ),
    );
  }

  Widget _buildNoticeBanner(String message) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.amber.shade50,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.amber.shade300),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.info_outline_rounded, size: 17, color: Colors.amber.shade900),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: TextStyle(fontSize: 12, color: Colors.amber.shade900),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEvaluationCard(
    BuildContext context, {
    required int round,
    required InterviewEvaluation eval,
  }) {
    final scoreText = eval.score % 1 == 0
        ? eval.score.toInt().toString()
        : eval.score.toStringAsFixed(1);
    final scoreColor = eval.score >= 7.5
        ? Colors.green.shade700
        : (eval.score >= 5.0 ? Colors.orange.shade800 : Colors.red.shade700);
    final scoreBg = eval.score >= 7.5
        ? Colors.green.shade50
        : (eval.score >= 5.0 ? Colors.orange.shade50 : Colors.red.shade50);

    return Card(
      key: Key('interview_evaluation_$round'),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: scoreColor.withValues(alpha: 0.4), width: 1.4),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    color: scoreBg,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: scoreColor.withValues(alpha: 0.5)),
                  ),
                  child: Text(
                    '$scoreText / 10',
                    key: Key('interview_score_$round'),
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w900,
                      color: scoreColor,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    eval.verdict,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: scoreColor,
                    ),
                  ),
                ),
              ],
            ),
            if (eval.strengths.isNotEmpty) ...[
              const SizedBox(height: 12),
              const Text(
                '✅ Điểm đã làm tốt',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 4),
              for (final s in eval.strengths)
                Padding(
                  padding: const EdgeInsets.only(bottom: 3),
                  child: Text('• $s', style: const TextStyle(fontSize: 13, height: 1.35)),
                ),
            ],
            if (eval.improvements.isNotEmpty) ...[
              const SizedBox(height: 10),
              const Text(
                '🔧 Điểm cần bổ sung',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 4),
              for (final imp in eval.improvements)
                Padding(
                  padding: const EdgeInsets.only(bottom: 3),
                  child: Text('• $imp', style: const TextStyle(fontSize: 13, height: 1.35)),
                ),
            ],
            const SizedBox(height: 12),
            const Text(
              '🎯 Gợi ý diễn đạt chuẩn khi phỏng vấn xin việc',
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 8),
            _buildSampleBox(
              context,
              title: '🇻🇳 Tiếng Việt',
              content: eval.sampleAnswerVi,
              onCopy: () => _copyText('mẫu trả lời Tiếng Việt', eval.sampleAnswerVi),
            ),
            const SizedBox(height: 8),
            _buildSampleBox(
              context,
              title: '🇬🇧 English',
              content: eval.sampleAnswerEn,
              onCopy: () => _copyText('mẫu trả lời English', eval.sampleAnswerEn),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSampleBox(
    BuildContext context, {
    required String title,
    required String content,
    required VoidCallback onCopy,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.grey.shade300),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                title,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  color: Theme.of(context).colorScheme.primary,
                ),
              ),
              const Spacer(),
              InkWell(
                onTap: onCopy,
                borderRadius: BorderRadius.circular(6),
                child: const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.copy_rounded, size: 14),
                      SizedBox(width: 4),
                      Text('Chép', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600)),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(content, style: const TextStyle(fontSize: 13, height: 1.38)),
        ],
      ),
    );
  }

  Widget _buildBottomBar(BuildContext context, MockInterviewProvider provider) {
    final colorScheme = Theme.of(context).colorScheme;

    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: Colors.white,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withAlpha(14),
            blurRadius: 8,
            offset: const Offset(0, -2),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: provider.canGenerateNext
            ? Row(
                children: [
                  OutlinedButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Kết thúc'),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton.icon(
                      key: const Key('next_interview_question_button'),
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFF0D9488),
                        foregroundColor: Colors.white,
                      ),
                      onPressed: _requestNextQuestion,
                      icon: const Icon(Icons.add_comment_rounded, size: 18),
                      label: Text(
                        'Hỏi thêm 1 câu tiếp (#${provider.rounds.length + 1})',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ],
              )
            : Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: TextField(
                      key: const Key('interview_answer_input'),
                      controller: _answerController,
                      enabled: provider.canTypeAnswer,
                      minLines: 1,
                      maxLines: 4,
                      textInputAction: TextInputAction.newline,
                      decoration: InputDecoration(
                        hintText: provider.canTypeAnswer
                            ? 'Nhập câu trả lời của bạn để AI chấm điểm...'
                            : 'Đang chờ AI xử lý...',
                        filled: true,
                        fillColor: colorScheme.surfaceContainerHighest.withValues(alpha: 0.45),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    key: const Key('send_interview_answer_button'),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(52, 48),
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                    ),
                    onPressed: provider.canTypeAnswer ? _sendAnswer : null,
                    child: const Icon(Icons.send_rounded, size: 20),
                  ),
                ],
              ),
      ),
    );
  }
}
