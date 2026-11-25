/// One person on a project, from `projects.list_members`.
class ProjectMember {
  const ProjectMember({
    required this.user,
    required this.fullName,
    required this.isActive,
  });

  final String user;
  final String fullName;
  final bool isActive;

  factory ProjectMember.fromJson(Map<String, dynamic> json) => ProjectMember(
    user: json['user']?.toString() ?? '',
    fullName: json['full_name']?.toString() ?? '',
    isActive:
        json['is_active'] == true ||
        json['is_active'] == 1 ||
        (json['is_active'] == null && json['status'] == 'Active'),
  );
}
