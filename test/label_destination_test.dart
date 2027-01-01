import 'package:branch_ops/features/documents/pdf_documents.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('label destination reads city - district - pincode', () {
    expect(labelDestination('Sangamner', 'Ahmednagar', '422605'), 'SANGAMNER - AHMEDNAGAR - 422605');
  });

  test('district equal to city shows once', () {
    expect(labelDestination('Pune', ' PUNE ', '411001'), 'PUNE - 411001');
  });

  test('blank parts are skipped', () {
    expect(labelDestination('Satara', null, '415001'), 'SATARA - 415001');
    expect(labelDestination(null, 'Raigad', ''), 'RAIGAD');
    expect(labelDestination(null, null, null), '');
  });

  test('the label text carries the district', () {
    const d = LabelData(
      companyName: 'T', trackingNumber: 'AL1', shipmentNumber: 'PUN-1', packages: 1,
      toLabel: 'Sangamner', toDistrict: 'Ahmednagar', toPincode: '422605',
    );
    expect(labelText(d, 1).destination, 'SANGAMNER - AHMEDNAGAR - 422605');
  });

  test('a long destination gets a smaller font on one-line labels', () {
    expect(destinationSize('PUNE - 411001', 9), 9);
    expect(destinationSize('SANGAMNER - AHMEDNAGAR - 422605', 9), closeTo(6.39, 0.01));
    expect(destinationSize('X' * 80, 9), 5.5);
  });
}
