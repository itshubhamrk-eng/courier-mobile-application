import 'package:branch_ops/features/masters/data/masters.dart';
import 'package:branch_ops/features/wallet/data/wallet_models.dart';
import 'package:branch_ops/features/wallet/presentation/wallet_page.dart';
import 'package:flutter_test/flutter_test.dart';

Branch _branch(String type, {String id = 'b1', String code = 'VND-HYDERABAD-EXPRESS-LOGISTICS'}) =>
    Branch(id: id, code: code, name: 'Hyderabad Express Logistics', type: type);

WalletSummary _summary({String branchId = 'b1', String? branchCode = 'VND-HYDERABAD-EXPRESS-LOGISTICS'}) =>
    WalletSummary.fromJson({'walletNumber': 'W-1', 'branchId': branchId, 'branchCode': ?branchCode});

void main() {
  group('shownBranchCode', () {
    test('hides the code of a vendor', () {
      expect(shownBranchCode('VND-X', branchType: vendorBranchType), isNull);
    });

    test('keeps the code of branches, CPs and hubs', () {
      for (final t in ['BRANCH', 'CHANNEL_PARTNER', 'HUB', null]) {
        expect(shownBranchCode('BR-1', branchType: t), 'BR-1', reason: '$t');
      }
    });

    test('hides the code while the branch type is not known', () {
      expect(shownBranchCode('BR-1', branchType: null, knownType: false), isNull);
    });

    test('an empty code is no code', () {
      expect(shownBranchCode('', branchType: 'HUB'), isNull);
      expect(shownBranchCode(null, branchType: 'HUB'), isNull);
    });
  });

  group('branchNameWithCode', () {
    test('a vendor shows its name only', () {
      expect(branchNameWithCode(_branch(vendorBranchType)), 'Hyderabad Express Logistics');
      expect(_branch(vendorBranchType).isVendor, isTrue);
    });

    test('other branches keep Name (CODE)', () {
      expect(branchNameWithCode(_branch('HUB', code: 'HUB-HYD')), 'Hyderabad Express Logistics (HUB-HYD)');
      expect(branchNameWithCode(_branch('BRANCH', code: 'BR-1')), 'Hyderabad Express Logistics (BR-1)');
      expect(_branch('HUB').isVendor, isFalse);
    });

    test('a branch without a code shows its name only', () {
      expect(branchNameWithCode(_branch('BRANCH', code: '')), 'Hyderabad Express Logistics');
    });
  });

  group('wallet header code', () {
    test('hidden for a vendor wallet', () {
      expect(walletBranchCode(_summary(), {'b1': _branch(vendorBranchType)}), isNull);
    });

    test('shown for a branch wallet', () {
      expect(walletBranchCode(_summary(branchCode: 'BR-1'), {'b1': _branch('BRANCH', code: 'BR-1')}), 'BR-1');
    });

    test('hidden until the branch directory is loaded', () {
      expect(walletBranchCode(_summary(branchCode: 'BR-1'), null), isNull);
      expect(walletBranchCode(_summary(branchCode: 'BR-1'), {'other': _branch('BRANCH', id: 'other')}), isNull);
    });
  });
}
