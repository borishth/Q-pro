/// One row from `forms.get_stage_forms`.
class FormSummary {
  const FormSummary({
    required this.id,
    required this.title,
    required this.status,
    required this.version,
    this.category,
    this.inspectionStage,
    this.inspectionStep,
    this.inspectionSteps,
  });

  final String id;
  final String title;
  final String status;
  final int version;

  /// Trade / discipline label, e.g. "Civil - Paint". Optional: older
  /// payloads without it still parse, and the UI simply hides the chip.
  final String? category;

  /// Inspection phase this form covers, e.g. "Pre", "During", "Post",
  /// with its position in the sequence ([inspectionStep] of
  /// [inspectionSteps]). All optional, for the same reason as [category].
  final String? inspectionStage;
  final int? inspectionStep;
  final int? inspectionSteps;

  bool get isActive => status == 'Active';

  /// "During 2/3", "Post 3/3", or just the phase name when the server sends
  /// no position. Null when the form has no inspection stage at all.
  String? get inspectionLabel {
    final stage = inspectionStage;
    if (stage == null || stage.isEmpty) return null;
    if (inspectionStep == null || inspectionSteps == null) return stage;
    return '$stage $inspectionStep/$inspectionSteps';
  }

  factory FormSummary.fromJson(Map<String, dynamic> json) => FormSummary(
    id: json['id']?.toString() ?? json['name']?.toString() ?? '',
    title:
        json['title']?.toString() ??
        json['form_name']?.toString() ??
        'Untitled form',
    status: json['status']?.toString() ?? 'Unknown',
    version: (json['version'] as num?)?.toInt() ?? 1,
    category: json['category']?.toString(),
    inspectionStage: json['inspection_stage']?.toString(),
    inspectionStep: (json['inspection_step'] as num?)?.toInt(),
    inspectionSteps: (json['inspection_steps'] as num?)?.toInt(),
  );
}
