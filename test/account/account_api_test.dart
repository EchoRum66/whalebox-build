import 'package:flutter_test/flutter_test.dart';
import 'package:whalebox/account/account_api.dart';

void main() {
  group('金额格式（照 dsh-go account_api.dart 的 Platform 规则）', () {
    test('零与极小值：0E-16 读作 0.00，不足一分读作 <0.01', () {
      expect(formatWalletAmount('0E-16'), '0.00');
      expect(formatWalletAmount('0'), '0.00');
      expect(formatWalletAmount('0.004'), '<0.01');
      expect(formatWalletAmount('0.00999'), '<0.01');
    });

    test('正数向下截到分并加千分位', () {
      expect(formatWalletAmount('16.234'), '16.23');
      expect(formatWalletAmount('16.239999'), '16.23');
      expect(formatWalletAmount('1234567.891'), '1,234,567.89');
      expect(formatWalletAmount('5.0000000000000000'), '5.00');
    });

    test('负数四舍五入，最小 0.01', () {
      expect(formatWalletAmount('-0.001'), '-0.01');
      expect(formatWalletAmount('-12.345'), '-12.35');
    });

    test('认不出的输入原样返回', () {
      expect(formatWalletAmount('abc'), 'abc');
    });
  });

  group('钱包求和', () {
    const wallets = <AccountWallet>[
      AccountWallet(currency: 'CNY', balance: '10.5'),
      AccountWallet(currency: 'CNY', balance: '0.25'),
      AccountWallet(currency: 'USD', balance: '3'),
    ];

    test('同币种求和走十进制字符串，不经过 double', () {
      expect(sumWallets(wallets, 'CNY'), '10.75');
      expect(sumWallets(wallets, 'USD'), '3');
      expect(sumWallets(wallets, 'JPY'), isNull);
    });

    test('按币种各一行；空列表读作 0.00 元', () {
      expect(walletLines(wallets), <String>['¥10.75', r'$3.00']);
      expect(walletLines(const <AccountWallet>[]), <String>['¥0.00']);
    });

    test('币种符号', () {
      expect(currencySymbol('CNY'), '¥');
      expect(currencySymbol('USD'), r'$');
      expect(currencySymbol('EUR'), 'EUR ');
    });
  });

  group('AccountView 解析', () {
    test('signed-out 没有 attempt', () {
      final view = AccountView.fromJson(<String, Object?>{'status': 'signed-out'});
      expect(view.signedIn, isFalse);
      expect(view.attempt, isNull);
      expect(view.links, isNull);
    });

    test('credential-stored 带 links 与 attempt', () {
      final view = AccountView.fromJson(<String, Object?>{
        'status': 'credential-stored',
        'links': <String, Object?>{
          'usageUrl': 'https://platform.deepseek.com/usage',
          'topUpUrl': 'https://platform.deepseek.com/top_up',
        },
        'attempt': <String, Object?>{
          'id': 'a1',
          'phase': 'waiting-browser',
          'authorizeUrl': 'https://platform.deepseek.com/dsh/authorize?x=1',
          'expiresAt': 1767225600000,
        },
      });
      expect(view.signedIn, isTrue);
      expect(view.links!.topUpUrl, contains('top_up'));
      expect(view.attempt!.phase, SignInPhase.waitingBrowser);
      expect(view.attempt!.authorizeUrl, contains('/dsh/authorize'));
      expect(view.attempt!.expiresAt, isNotNull);
    });

    test('未知 status 抛协议错误', () {
      expect(
        () => AccountView.fromJson(<String, Object?>{'status': 'weird'}),
        throwsA(isA<AccountProtocolError>()),
      );
    });

    test('phone phase 映射与「进行中」判定', () {
      expect(SignInPhase.fromWire('waiting-browser'), SignInPhase.waitingBrowser);
      expect(SignInPhase.fromWire('committing'), SignInPhase.committing);
      expect(SignInPhase.fromWire('nope'), isNull);
      expect(SignInPhase.exchanging.isActive, isTrue);
      expect(SignInPhase.succeeded.isActive, isFalse);
      expect(SignInErrorCode.fromWire('no-response'), SignInErrorCode.noResponse);
      expect(SignInErrorCode.fromWire('something-new'), SignInErrorCode.unknown);
    });
  });

  group('profile 解析', () {
    test('contact 保留打码，displayName 依次退回', () {
      final p = AccountProfile.fromJson(<String, Object?>{
        'contact': '305******08@qq.com',
      });
      expect(p.displayName, '305******08@qq.com');
      final named = AccountProfile.fromJson(<String, Object?>{'name': '  ', 'contact': 'a***@x.com'});
      expect(named.displayName, 'a***@x.com');
      expect(const AccountProfile().displayName, 'DeepSeek 账号');
    });
  });

  group('API Key 展示', () {
    test('normalize 去掉空白', () {
      expect(normalizeApiKey(' sk-ab cd\n'), 'sk-abcd');
    });

    test('短打码形式', () {
      expect(maskApiKey(''), '');
      expect(maskApiKey('sk-短'), '••••');
      expect(maskApiKey('sk-0123456789abcdefbdc3'), 'sk-…bdc3');
      expect(maskApiKey('0123456789'), '01…6789');
    });
  });
}
