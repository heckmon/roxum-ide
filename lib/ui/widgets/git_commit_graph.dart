import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:roxum/utils/functions.dart';
import 'package:roxum/utils/themes.dart';

const List<Color> _gitGraphColors = [
  Color(0xFF569CD6),
  Color(0xFFD7BA7D),
  Color(0xFFC586C0),
  Color(0xFF4EC9B0),
  Color(0xFFD16969),
  Color(0xFF6A9955),
  Color(0xFFCE9178),
  Color(0xFFB5CEA8),
  Color(0xFFDCDCAA),
  Color(0xFF4FC1FF),
];

Color _getGraphColor(int index) {
  return _gitGraphColors[index % _gitGraphColors.length];
}

const double _graphLineWidth = 1.8;
const double _graphNodeStrokeWidth = 1.6;
const double _graphNodeRadius = 4;
const double _graphMergeRingRadius = 5.5;
const double _graphReferenceCapRadius = 6;
const double _graphReferenceRingRadius = 5.5;
const double _graphReferenceCenterRadius = 3.5;
const double _graphBranchOffset = 6;
const double _graphIncomingStop = 4;
const double _graphLaneShiftHeight = 7;

Path _passThroughPath(double fromX, double toX, double rowHeight) {
  final shiftStart = rowHeight - _graphLaneShiftHeight;
  return Path()
    ..moveTo(fromX, 0)
    ..lineTo(fromX, shiftStart)
    ..cubicTo(
      fromX,
      shiftStart + _graphLaneShiftHeight * 0.5,
      toX,
      shiftStart + _graphLaneShiftHeight * 0.5,
      toX,
      rowHeight,
    );
}

class GitGraphPainter extends CustomPainter {
  final CommitRowInfo rowInfo;
  final double laneWidth;
  final double rowHeight;
  final Color textColor;
  final Color secondaryTextColor;
  final Color backgroundColor;
  final double maxWidth;

  final double graphWidth;

  GitGraphPainter({
    required this.rowInfo,
    required this.textColor,
    required this.secondaryTextColor,
    required this.backgroundColor,
    required this.maxWidth,
    required this.graphWidth,
    this.laneWidth = 12,
    this.rowHeight = 36,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final linePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = _graphLineWidth
      ..strokeCap = StrokeCap.round;

    final commitX = rowInfo.commitLane * laneWidth + laneWidth / 2;
    final commitY = rowHeight / 2;

    canvas.save();
    canvas.clipRect(Rect.fromLTWH(0, 0, graphWidth, rowHeight));

    if (rowInfo.hasIncoming) {
      linePaint.color = _getGraphColor(rowInfo.colorIndex);
      canvas.drawLine(
        Offset(commitX, 0),
        Offset(commitX, commitY - _graphIncomingStop),
        linePaint,
      );
    }

    for (final line in rowInfo.lines) {
      _drawLine(canvas, linePaint, line, commitX, commitY);
    }

    _drawNode(canvas, commitX, commitY);
    canvas.restore();

    final double textStartX = graphWidth;
    final double availableWidth = maxWidth - textStartX;

    if (availableWidth > 50) {
      var messageStartX = textStartX;
      var messageWidth = availableWidth;
      if (rowInfo.commit.isMerge) {
        final badgeAdvance = _drawMergeBadge(
          canvas,
          textStartX,
          _getGraphColor(rowInfo.colorIndex),
        );
        messageStartX += badgeAdvance;
        messageWidth = max(0.0, messageWidth - badgeAdvance);
      }

      final messagePainter = TextPainter(
        text: TextSpan(
          text: rowInfo.commit.message,
          style: TextStyle(color: textColor, fontSize: 13, height: 1.2),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
        ellipsis: '...',
      );
      messagePainter.layout(maxWidth: messageWidth);
      messagePainter.paint(canvas, Offset(messageStartX, 6));
      messagePainter.dispose();

      final shortHash = rowInfo.commit.hash.length > 7
          ? rowInfo.commit.hash.substring(0, 7)
          : rowInfo.commit.hash;
      final hiddenLanes = rowInfo.laneCount - gitGraphMaxLanes;
      final laneNote = hiddenLanes > 0 ? ' • +$hiddenLanes lanes' : '';
      final authorPainter = TextPainter(
        text: TextSpan(
          text: '${rowInfo.commit.author} • $shortHash$laneNote',
          style: TextStyle(
            color: secondaryTextColor,
            fontSize: 10,
            height: 1.2,
          ),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
        ellipsis: '...',
      );
      authorPainter.layout(maxWidth: availableWidth);
      authorPainter.paint(canvas, Offset(textStartX, 22));
      authorPainter.dispose();
    }
  }

  double _drawMergeBadge(Canvas canvas, double x, Color color) {
    final badgePainter = TextPainter(
      text: TextSpan(
        text: 'Merge',
        style: TextStyle(
          color: color,
          fontSize: 9,
          fontWeight: FontWeight.w500,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();

    final badgeWidth = badgePainter.width + 8;
    final badgeHeight = badgePainter.height + 2;
    final badgeRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(x, 8, badgeWidth, badgeHeight),
      const Radius.circular(3),
    );
    canvas.drawRRect(
      badgeRect,
      Paint()
        ..color = color.withAlpha(40)
        ..style = PaintingStyle.fill,
    );
    canvas.drawRRect(
      badgeRect,
      Paint()
        ..color = color.withAlpha(100)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );
    badgePainter.paint(canvas, Offset(x + 4, 8));
    badgePainter.dispose();
    return badgeWidth + 6;
  }

  void _drawLine(
    Canvas canvas,
    Paint paint,
    GraphLine line,
    double commitX,
    double commitY,
  ) {
    final fromX = line.fromLane * laneWidth + laneWidth / 2;
    final toX = line.toLane * laneWidth + laneWidth / 2;
    paint.color = _getGraphColor(line.colorIndex);

    if (line.fromLane == line.toLane) {
      if (line.kind == GraphLineKind.passThrough) {
        canvas.drawLine(Offset(fromX, 0), Offset(fromX, rowHeight), paint);
      } else if (line.kind == GraphLineKind.outgoing) {
        canvas.drawLine(
          Offset(commitX, commitY),
          Offset(toX, rowHeight),
          paint,
        );
      }
      return;
    }

    switch (line.kind) {
      case GraphLineKind.passThrough:
        canvas.drawPath(_passThroughPath(fromX, toX, rowHeight), paint);
      case GraphLineKind.incoming:
        final direction = commitX > fromX ? 1.0 : -1.0;
        final offset = min(_graphBranchOffset, (commitX - fromX).abs() / 2);
        final path = Path()
          ..moveTo(fromX, 0)
          ..cubicTo(
            fromX, _graphBranchOffset,
            commitX - direction * offset + (laneWidth / 1.5), commitY - _graphBranchOffset + (laneWidth / 4),
            commitX, commitY,
          );
        canvas.drawPath(path, paint);
      case GraphLineKind.outgoing:
        final direction = toX > fromX ? 1.0 : -1.0;
        final offset = min(_graphBranchOffset, (toX - fromX).abs() / 2);
        final path = Path()
          ..moveTo(commitX, commitY)
          ..cubicTo(
            commitX + direction * offset, commitY + _graphBranchOffset,
            toX - (laneWidth / 4), rowHeight - offset - (laneWidth / 1.5),
            toX, rowHeight,
          );
        canvas.drawPath(path, paint);
    }
  }

  void _drawNode(Canvas canvas, double x, double y) {
    final color = _getGraphColor(rowInfo.colorIndex);
    final center = Offset(x, y);
    final nodePaint = Paint()..style = PaintingStyle.fill;
    final nodeStrokePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = _graphNodeStrokeWidth;
    final nodeCapPaint = Paint()..style = PaintingStyle.fill;

    if (rowInfo.commit.isHead || rowInfo.commit.isRemoteHead) {
      nodeCapPaint.color = backgroundColor;
      canvas.drawCircle(center, _graphReferenceCapRadius, nodeCapPaint);
      nodeStrokePaint.color = color.withAlpha(220);
      canvas.drawCircle(center, _graphReferenceRingRadius, nodeStrokePaint);
      nodePaint.color = color;
      canvas.drawCircle(center, _graphReferenceCenterRadius, nodePaint);
    } else if (rowInfo.commit.isMerge) {
      nodePaint.color = color;
      canvas.drawCircle(center, _graphNodeRadius, nodePaint);
      nodeStrokePaint.color = color.withAlpha(180);
      canvas.drawCircle(center, _graphMergeRingRadius, nodeStrokePaint);
    } else {
      nodePaint.color = color;
      canvas.drawCircle(center, _graphNodeRadius, nodePaint);
    }
  }

  @override
  bool shouldRepaint(covariant GitGraphPainter oldDelegate) {
    return oldDelegate.rowInfo != rowInfo ||
        oldDelegate.maxWidth != maxWidth ||
        oldDelegate.graphWidth != graphWidth ||
        oldDelegate.textColor != textColor ||
        oldDelegate.secondaryTextColor != secondaryTextColor ||
        oldDelegate.backgroundColor != backgroundColor ||
        oldDelegate.laneWidth != laneWidth ||
        oldDelegate.rowHeight != rowHeight;
  }
}

const double gitGraphTextGap = 4;
const int gitGraphMaxLanes = 16;

class GitCommitGraph extends StatefulWidget {
  final List<CommitNode> commits;
  final AppTheme appTheme;

  const GitCommitGraph({
    super.key,
    required this.commits,
    required this.appTheme,
  });

  @override
  State<GitCommitGraph> createState() => _GitCommitGraphState();
}

class _GitCommitGraphState extends State<GitCommitGraph> {
  late List<CommitRowInfo> _rowInfos;

  @override
  void initState() {
    super.initState();
    _rowInfos = assignGitGraphLanes(widget.commits);
  }

  @override
  void didUpdateWidget(covariant GitCommitGraph oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.commits, widget.commits)) {
      _rowInfos = assignGitGraphLanes(widget.commits);
    }
  }

  @override
  Widget build(BuildContext context) {
    final rowInfos = _rowInfos;

    const double laneWidth = 12;
    const double rowHeight = 36;
    int maxLaneCount = 1;
    for (final rowInfo in rowInfos) {
      if (rowInfo.laneCount > maxLaneCount) {
        maxLaneCount = rowInfo.laneCount;
      }
    }

    final int visibleLaneCount = min(maxLaneCount, gitGraphMaxLanes);
    final double maxGraphWidth = visibleLaneCount * laneWidth + gitGraphTextGap;
    final double contentWidth = max(500.0, maxGraphWidth + 260.0);

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: SizedBox(
        width: contentWidth,
        height: rowInfos.length * rowHeight,
        child: ListView.builder(
          padding: EdgeInsets.zero,
          physics: const NeverScrollableScrollPhysics(),
          shrinkWrap: true,
          itemCount: rowInfos.length,
          itemBuilder: (context, index) {
            final rowInfo = rowInfos[index];
            final double rowGraphWidth =
              min(rowInfo.laneCount, gitGraphMaxLanes) * laneWidth +
              gitGraphTextGap;
            return SizedBox(
              height: rowHeight,
              child: CustomPaint(
                size: Size(contentWidth, rowHeight),
                painter: GitGraphPainter(
                  rowInfo: rowInfo,
                  textColor: widget.appTheme.selectScreenCardTextColor,
                  secondaryTextColor:
                      widget.appTheme.selectScreenCardTextColor.withAlpha(150),
                  backgroundColor: widget.appTheme.scaffoldBg,
                  maxWidth: contentWidth,
                  graphWidth: rowGraphWidth,
                  laneWidth: laneWidth,
                  rowHeight: rowHeight,
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class CommitGraphView extends StatelessWidget {
  final List<CommitNode> commits;
  final String? graphError;
  final AppTheme appTheme;
  final ScrollController scrollController;

  const CommitGraphView({
    super.key,
    required this.commits,
    required this.graphError,
    required this.appTheme,
    required this.scrollController,
  });

  @override
  Widget build(BuildContext context) {
    final graph = Scrollbar(
      controller: scrollController,
      thumbVisibility: commits.length > 10,
      child: SingleChildScrollView(
        controller: scrollController,
        child: GitCommitGraph(commits: commits, appTheme: appTheme),
      ),
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (graphError != null)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 4),
            child: Text(
              'Could not refresh commit history: $graphError',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.redAccent, fontSize: 11),
            ),
          )
        else
          const SizedBox.shrink(),
        Flexible(child: graph),
      ],
    );
  }
}