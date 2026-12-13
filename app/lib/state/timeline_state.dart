// DSH 0.3's Timeline (`@deepseek-ai/dsh-timeline`, experimental, off by
// default): task trees in place of the todo list, and timed reports. The
// session projection `timeline` carries the view; this reads it and measures
// progress the way the plugin's own bar does (`src/tasks.ts` measureAll).

import 'package:dsh_client/dsh_client.dart' show DshProtocolException, TimelineAnnotation;

Map<String, Object?>? _map(Object? v) => v is Map ? v.cast<String, Object?>() : null;
List<Object?>? _list(Object? v) => v is List ? v.cast<Object?>() : null;
String? _str(Object? v) => v is String ? v : null;
int? _int(Object? v) => v is num && v.isFinite ? v.round() : null;

/// `pending`, `active`, `paused`, `blocked`, `done` or `retired`.
typedef TimelineStatus = String;

class TimelineTask {
  const TimelineTask({
    required this.id,
    required this.parent,
    required this.title,
    required this.status,
    required this.done,
    required this.total,
    required this.timeShare,
    this.description = '',
    this.note = '',
    this.details = '',
    this.priority,
    this.updatedAt = 0,
  });

  static TimelineTask? fromJson(Object? value) {
    final json = _map(value);
    final id = _str(json?['id']);
    final title = _str(json?['title']);
    final status = _str(json?['status']);
    final done = _list(json?['done']);
    if (json == null || id == null || title == null || status == null || done == null || done.length != 2) return null;
    final total = (done[1] as num?)?.toDouble() ?? 0;
    if (total <= 0) return null;
    return TimelineTask(
      id: id,
      parent: _str(json['parent']),
      title: title,
      status: status,
      done: (done[0] as num?)?.toDouble() ?? 0,
      total: total,
      timeShare: (json['timeShare'] as num?)?.toDouble() ?? 1,
      description: _str(json['description']) ?? '',
      note: _str(json['note']) ?? '',
      details: _str(json['details']) ?? '',
      priority: _str(json['priority']),
      updatedAt: _int(json['updatedAt']) ?? 0,
    );
  }

  final String id;
  final String? parent;
  final String title;
  final TimelineStatus status;

  /// Steps finished out of [total], as the agent last recorded them.
  final double done;
  final double total;

  /// Weight against the siblings under the same parent.
  final double timeShare;
  final String description;
  final String note;
  final String details;

  /// `P0`…`P3`, or null.
  final String? priority;
  final int updatedAt;
}

class TimelineTree {
  const TimelineTree({required this.id, required this.title, required this.tasks, this.description = ''});

  static TimelineTree? fromJson(Object? value) {
    final json = _map(value);
    final id = _str(json?['id']);
    final title = _str(json?['title']);
    if (json == null || id == null || title == null) return null;
    return TimelineTree(
      id: id,
      title: title,
      description: _str(json['description']) ?? '',
      tasks: [...?_list(json['tasks'])?.map(TimelineTask.fromJson).nonNulls],
    );
  }

  final String id;
  final String title;
  final String description;
  final List<TimelineTask> tasks;

  /// Children in the plan's order; the virtual root is null.
  List<TimelineTask> childrenOf(String? parent) => [
    for (final task in tasks)
      if (task.parent == parent && task.status != 'retired') task,
  ];

  /// The tasks being worked on now: active ones with nothing under them.
  List<TimelineTask> get working {
    final parents = {
      for (final task in tasks)
        if (task.status != 'retired') task.parent,
    };
    return [
      for (final task in tasks)
        if (task.status == 'active' && !parents.contains(task.id)) task,
    ];
  }

  /// When the agent last touched any task; 0 when none says.
  int get updatedAt => tasks.fold(0, (latest, task) => task.updatedAt > latest ? task.updatedAt : latest);
}

class TimelineReport {
  const TimelineReport({
    required this.id,
    required this.level,
    required this.start,
    required this.end,
    required this.progress,
    this.uncertainties = const [],
    this.userActions = const [],
  });

  static TimelineReport? fromJson(Object? value) {
    final json = _map(value);
    final id = _str(json?['id']);
    final level = _int(json?['level']);
    final start = _int(json?['start']);
    final end = _int(json?['end']);
    final summary = _map(json?['summary']);
    if (json == null || id == null || level == null || start == null || end == null || summary == null) return null;
    List<String> lines(String key) => [...?_list(summary[key])?.map(_str).nonNulls];
    return TimelineReport(
      id: id,
      level: level,
      start: start,
      end: end,
      progress: lines('progress'),
      uncertainties: lines('uncertainties'),
      userActions: lines('userActions'),
    );
  }

  final String id;

  /// 0 is the shortest interval (15 minutes by default); each level up sums
  /// the one below it.
  final int level;
  final int start;
  final int end;
  final List<String> progress;
  final List<String> uncertainties;
  final List<String> userActions;
}

class TimelineView {
  const TimelineView({required this.trees, required this.reports, this.annotations = const [], this.activeTreeId});

  /// Null when the session has no Timeline (the plugin is off, or an older host).
  static TimelineView? fromJson(Object? value) {
    final json = _map(value);
    if (json == null) return null;
    return TimelineView(
      trees: [...?_list(json['trees'])?.map(TimelineTree.fromJson).nonNulls],
      reports: [...?_list(json['reports'])?.map(TimelineReport.fromJson).nonNulls],
      annotations: [...?_list(json['annotations'])?.map(_annotation).nonNulls],
      activeTreeId: _str(json['activeTreeId']),
    );
  }

  final List<TimelineTree> trees;
  final List<TimelineReport> reports;

  /// Notes left on trees, tasks and reports, with the agent's replies and
  /// pause/resume receipts; oldest first.
  final List<TimelineAnnotation> annotations;
  final String? activeTreeId;

  /// The notes on one tree (with [task] null) or one task of it.
  List<TimelineAnnotation> notesOn(String tree, [String? task]) => [
    for (final note in annotations)
      if (note.target.treeId == tree && note.target.taskId == task) note,
  ];

  /// The tree the bar shows: the active one, else the newest.
  TimelineTree? get shown {
    for (final tree in trees) {
      if (tree.id == activeTreeId) return tree;
    }
    return trees.lastOrNull;
  }

  bool get isEmpty => trees.isEmpty && reports.isEmpty;
}

/// One task's or group's completion, and the bar's four segments.
class TimelineMeasure {
  const TimelineMeasure({required this.progress, required this.status, required this.parts, required this.leaves});

  final double progress;
  final TimelineStatus status;

  /// Fractions of the bar for `done`, `active`, `pending` and `blocked`; they sum to 1.
  final Map<String, double> parts;

  /// How many leaf tasks fall in each of those four.
  final Map<String, int> leaves;
}

const timelineSegments = ['done', 'active', 'pending', 'blocked'];

String _remainder(TimelineStatus status) => status == 'active' || status == 'blocked' ? status : 'pending';

/// Every task's and group's measure, the whole tree under the null key; the
/// plugin's measureAll, so the phone shows the same percentages as the web.
Map<String?, TimelineMeasure> measureTimeline(TimelineTree tree) {
  final children = <String?, List<TimelineTask>>{};
  for (final task in tree.tasks) {
    if (task.status == 'retired') continue;
    (children[task.parent] ??= []).add(task);
  }
  final result = <String?, TimelineMeasure>{};

  TimelineMeasure? visit(String? id) {
    final rows = children[id];
    if (rows == null) return null;
    final values = [
      for (final task in rows)
        (
          task: task,
          value:
              visit(task.id) ??
              () {
                final progress = task.status == 'done' ? 1.0 : task.done / task.total;
                return TimelineMeasure(
                  progress: progress,
                  status: task.status,
                  parts: {
                    for (final s in timelineSegments) s: 0.0,
                    'done': progress,
                    _remainder(task.status): 1 - progress,
                  },
                  leaves: {
                    for (final s in timelineSegments) s: 0,
                    task.status == 'done' ? 'done' : _remainder(task.status): 1,
                  },
                );
              }(),
        ),
    ];
    for (final (:task, :value) in values) {
      result[task.id] = value;
    }
    final largest = rows.map((t) => t.timeShare).reduce((a, b) => a > b ? a : b);
    final total = values.fold(0.0, (sum, v) => sum + v.task.timeShare / largest);
    final states = values.map((v) => v.value.status).toList();
    final status = states.every((s) => s == 'done')
        ? 'done'
        : states.contains('active')
        ? 'active'
        : states.contains('blocked')
        ? 'blocked'
        : states.contains('paused')
        ? 'paused'
        : 'pending';
    final weighted = values.fold(0.0, (sum, v) => sum + v.task.timeShare / largest * v.value.progress);
    final progress = status == 'done' ? 1.0 : (weighted / total).clamp(0.0, 0.9999);
    final parts = {for (final s in timelineSegments) s: 0.0};
    final leaves = {for (final s in timelineSegments) s: 0};
    for (final (:task, :value) in values) {
      for (final s in timelineSegments) {
        parts[s] = parts[s]! + task.timeShare / largest / total * value.parts[s]!;
        leaves[s] = leaves[s]! + value.leaves[s]!;
      }
    }
    // The done share follows the capped progress; the rest keeps its proportions.
    parts['done'] = progress;
    final rest = parts['active']! + parts['pending']! + parts['blocked']!;
    for (final s in const ['active', 'pending', 'blocked']) {
      parts[s] = rest == 0 ? 0 : parts[s]! / rest * (1 - progress);
    }
    if (rest == 0) parts[_remainder(status)] = 1 - progress;
    final measure = TimelineMeasure(progress: progress, status: status, parts: parts, leaves: leaves);
    result[id] = measure;
    return measure;
  }

  visit(null);
  return result;
}

/// One note the Host wrote that this App cannot read is left out, not the whole view.
TimelineAnnotation? _annotation(Object? value) {
  try {
    return TimelineAnnotation.fromJson(value);
  } on DshProtocolException {
    return null;
  }
}
