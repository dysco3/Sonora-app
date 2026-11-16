/// Keep the precision in the tag: a year must not become January 1.
String? normalizeReleaseDate(String? value) {
  if (value == null) return null;
  final match = RegExp(
    r'^(\d{4})(?:[-/.](\d{1,2})(?:[-/.](\d{1,2}))?)?(?:[T\s].*)?$',
  ).firstMatch(value.trim());
  if (match == null) return null;
  final year = int.parse(match[1]!);
  final month = match[2] == null ? null : int.parse(match[2]!);
  final day = match[3] == null ? null : int.parse(match[3]!);
  if (year < 1 || year > 9999 || (month != null && (month < 1 || month > 12))) {
    return null;
  }
  if (day != null) {
    final date = DateTime(year, month!, day);
    if (date.year != year || date.month != month || date.day != day) {
      return null;
    }
  }
  return [
    match[1]!,
    if (month != null) '$month'.padLeft(2, '0'),
    if (day != null) '$day'.padLeft(2, '0'),
  ].join('-');
}

String formatReleaseDate(String value) {
  final parts = value.split('-').map(int.parse).toList();
  return '${parts[0]}년${parts.length > 1 ? ' ${parts[1]}월' : ''}'
      '${parts.length > 2 ? ' ${parts[2]}일' : ''}';
}
