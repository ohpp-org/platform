import 'package:ohpp_client/core/edition.dart';

/// Keep the provider's exact option label, including whitespace. An option
/// key by itself cannot tell us which meaning the account holder accepted.
class RuleScope {
  final Map<String, dynamic> rule;
  const RuleScope(this.rule);
  bool get device => rule['authLevel'] == 'requiredDevice';
  bool get automatic => rule['autoRespondEnabled'] == true;
  bool get managed =>
      device ||
      automatic ||
      conditions.any((c) => c['field'] == 'autoRespondOptionLabel');
  Iterable<Map> get conditions =>
      (rule['conditions'] as List? ?? const []).whereType<Map>();
  String get service => rule['appId'] ?? 'all services';

  String? _exact(String field) {
    final matches = conditions.where(
      (c) => c['field'] == field && c['operator'] == 'equals',
    );
    if (matches.length != 1) return null;
    final value = matches.single['value'];
    return value is String && value.trim().isNotEmpty ? value : null;
  }

  String get description {
    final category = _exact('category');
    final label = _exact('autoRespondOptionLabel');
    final key = rule['autoRespondOption'];
    final scope = category != null ? '$service · $category' : service;
    if (device) {
      const requirement =
          hosted
              ? 'A linked iPhone and Face ID are required. Without that iPhone, questions may go unanswered. Turning this off won’t change earlier questions.'
              : 'Enrolled iPhone and Face ID required. Without that phone, questions can go unanswered. Turning this off won’t release earlier questions.';
      return '$scope\n$requirement';
    }
    if (managed) {
      if (!automatic ||
          category == null ||
          label == null ||
          key is! String ||
          key.isEmpty ||
          rule['appId'] == null ||
          conditions.length != 2 ||
          rule['authLevel'] != 'none' ||
          (rule['autoRespondValue'] ?? '') != '') {
        const warning =
            hosted
                ? 'Choose again in Saved choices on the web before relying on this rule.'
                : 'Choose again in Portal before relying on this choice.';
        return '$scope\n$warning${key == null ? '' : ' Saved key · $key'}';
      }
      const eligibility =
          hosted
              ? 'While on, this rule answers eligible future questions when both the option key and label match. The question itself can change.'
              : 'Only for future eligible questions while enabled. The key and label must match. The question itself can change.';
      return '$scope\nAutomatic answer “$label” · key $key\n$eligibility';
    }
    return [
      'For $service',
      for (final condition in conditions) describeCondition(condition),
    ].join('\n');
  }
}

String describeCondition(Map condition) {
  final field = switch (condition['field']) {
    'appId' => 'Service',
    'type' => 'Question type',
    'summary' => 'Summary',
    'description' => 'Description',
    'category' => 'Category',
    _ => condition['field'],
  };
  final operator = switch (condition['operator']) {
    'notEquals' => 'doesn’t equal',
    'equals' => 'is',
    _ => condition['operator'],
  };
  return '$field $operator “${condition['value']}”';
}
