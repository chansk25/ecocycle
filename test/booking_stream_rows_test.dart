import 'package:ecocycle/src/models/service_flow_data.dart';
import 'package:ecocycle/src/services/booking_store.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _row(String id, String status) => {
  'booking_id': id,
  'booking_status': status,
};

void main() {
  test('a booking the stream appended twice is shown once and current', () {
    // The realtime INSERT arrived after the first read, so `new` is listed
    // twice; the admin's update then reached only the first copy.
    final rows = [
      _row('new', 'assigned'),
      _row('new', 'pending'),
      _row('old', 'completed'),
    ];

    expect(repeatedBookingIds(rows), {'new'});

    final shown = oneRowPerBooking(rows, {'new': _row('new', 'assigned')});
    expect(shown.map((row) => row['booking_id']), ['new', 'old']);
    expect(shown.first['booking_status'], 'assigned');
  });

  test('the stale copy listed first is still replaced by the current row', () {
    final rows = [_row('new', 'pending'), _row('new', 'assigned')];
    final shown = oneRowPerBooking(rows, {'new': _row('new', 'assigned')});
    expect(shown, hasLength(1));
    expect(shown.single['booking_status'], 'assigned');
  });

  test('a list without repeats is left as it is', () {
    final rows = [_row('a', 'pending'), _row('b', 'completed')];
    expect(repeatedBookingIds(rows), isEmpty);
    expect(oneRowPerBooking(rows, const {}), rows);
  });

  test('amounts group thousands, estimates drop the cents', () {
    expect(formatRm(1995), 'RM 1,995.00');
    expect(formatRm(499), 'RM 499.00');
    expect(formatRmWhole(1091), 'RM 1,091');
    expect(formatRmWhole(900), 'RM 900');
  });
}
