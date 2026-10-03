/// Formats [date] as `YYYY-MM-DD`, the one date format this app shows a
/// Reviewer anywhere - capture dates, Album date ranges.
String formatDate(DateTime date) =>
    '${date.year}-${date.month.toString().padLeft(2, '0')}-'
    '${date.day.toString().padLeft(2, '0')}';
