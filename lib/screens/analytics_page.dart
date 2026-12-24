import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../main.dart' show CrispColorScheme;
import '../repositories/analytics_repository.dart';
import '../widgets/contact_avatar.dart';
import '../widgets/crisp_page_header.dart';
import '../widgets/skeleton_loader.dart';
import 'review_page.dart';

/// Insights tab: the period review entry point and pending follow-ups.
class AnalyticsPage extends StatefulWidget {
  const AnalyticsPage({super.key});

  @override
  State<AnalyticsPage> createState() => _AnalyticsPageState();
}

class _AnalyticsPageState extends State<AnalyticsPage>
    with AutomaticKeepAliveClientMixin {
  final AnalyticsRepository _repository = AnalyticsRepository();

  AnalyticsSummary? _summary;
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadSummary();
  }

  Future<void> _loadSummary() async {
    setState(() {
      _isLoading = true;
    });
    final stopwatch = Stopwatch()..start();

    AnalyticsSummary? summary;
    try {
      summary = await _repository.buildSummary(rangeEnd: DateTime.now());
    } catch (_) {
      // Surface the error state instead of leaving the page spinning.
    }

    final elapsed = stopwatch.elapsedMilliseconds;
    if (elapsed < 300) {
      await Future.delayed(Duration(milliseconds: 300 - elapsed));
    }

    if (!mounted) return;
    setState(() {
      _summary = summary;
      _isLoading = false;
    });
  }

  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            const CrispPageHeader(title: 'Insights'),
            Expanded(
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 300),
                child: _buildBody(),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBody() {
    if (_isLoading) {
      return const _AnalyticsSkeleton(key: ValueKey('loading'));
    }

    final summary = _summary;
    if (summary == null) {
      return const Center(
        key: ValueKey('error'),
        child: Text('Unable to load analytics.'),
      );
    }

    return RefreshIndicator(
      key: const ValueKey('content'),
      onRefresh: _loadSummary,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.only(top: 4, bottom: 24),
        children: [
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 20),
            child: PeriodReviewCard(),
          ),
          const CrispSectionTitle('Follow-up reminders'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: FollowUpRemindersCard(summary: summary),
          ),
        ],
      ),
    );
  }
}

/// Opens the period review.
class PeriodReviewCard extends StatelessWidget {
  const PeriodReviewCard({super.key});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return _CrispCard(
      child: InkWell(
        onTap: () {
          Navigator.of(
            context,
          ).push(MaterialPageRoute<void>(builder: (_) => const ReviewPage()));
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: colorScheme.greenTint,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  Icons.trending_up_rounded,
                  color: colorScheme.primary,
                  size: 20,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Period review',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: colorScheme.onSurface,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Month, semester, year — who actually moved',
                      style: TextStyle(
                        fontSize: 13,
                        color: colorScheme.secondaryText,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(
                Icons.chevron_right_rounded,
                size: 18,
                color: colorScheme.secondaryText,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Contacts with a pending follow-up, longest gap first.
class FollowUpRemindersCard extends StatelessWidget {
  const FollowUpRemindersCard({super.key, required this.summary});

  final AnalyticsSummary summary;

  @override
  Widget build(BuildContext context) {
    final gaps =
        summary.contactGaps.where((gap) => gap.hasFollowUp).take(6).toList();
    final colorScheme = Theme.of(context).colorScheme;
    if (gaps.isEmpty) {
      return _CrispCard(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Text(
            'No pending follow-ups. Add a follow-up date when logging '
            'an interaction to see reminders here.',
            style: TextStyle(fontSize: 13, color: colorScheme.secondaryText),
          ),
        ),
      );
    }

    return _CrispCard(
      child: Column(
        children: [
          for (var i = 0; i < gaps.length; i++) ...[
            if (i > 0) Divider(height: 1, color: colorScheme.hairline),
            _FollowUpRow(gap: gaps[i]),
          ],
        ],
      ),
    );
  }
}

class _FollowUpRow extends StatelessWidget {
  const _FollowUpRow({required this.gap});

  final ContactGap gap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final contact = gap.contact;
    final dueAt = gap.followUpAt?.toLocal();
    final daysLeft = dueAt == null ? null : _daysFromToday(dueAt);
    final note = gap.followUpNote?.trim() ?? '';

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          if (contact != null) ...[
            ContactAvatar(contact: contact, radius: 18),
            const SizedBox(width: 12),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  gap.contactName,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: colorScheme.onSurface,
                  ),
                ),
                if (note.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    note,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      color: colorScheme.secondaryText,
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (daysLeft != null) ...[
            const SizedBox(width: 12),
            Text(
              _formatDue(dueAt!, daysLeft),
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: daysLeft < 0
                    ? colorScheme.error
                    : colorScheme.secondaryText,
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// Calendar days from today to [date]; negative once it is overdue.
  static int _daysFromToday(DateTime date) {
    final now = DateTime.now();
    return DateTime.utc(date.year, date.month, date.day)
        .difference(DateTime.utc(now.year, now.month, now.day))
        .inDays;
  }

  static String _formatDue(DateTime date, int daysLeft) {
    if (daysLeft == -1) return '1 day late';
    if (daysLeft < 0) return '${-daysLeft} days late';
    if (daysLeft == 0) return 'Today';
    if (daysLeft == 1) return 'Tomorrow';
    return date.year == DateTime.now().year
        ? DateFormat.MMMd().format(date)
        : DateFormat.yMMMd().format(date);
  }
}

/// The shared card style: surface, 1px border, 18px radius.
class _CrispCard extends StatelessWidget {
  const _CrispCard({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Material(
      color: colorScheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: colorScheme.cardBorder),
      ),
      clipBehavior: Clip.antiAlias,
      child: child,
    );
  }
}

class _AnalyticsSkeleton extends StatelessWidget {
  const _AnalyticsSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    return SkeletonLoader(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
        physics: const NeverScrollableScrollPhysics(),
        children: const [
          SkeletonBox(height: 72), // Period review
          SizedBox(height: 16),
          SkeletonBox(height: 280), // Follow-up reminders
        ],
      ),
    );
  }
}
