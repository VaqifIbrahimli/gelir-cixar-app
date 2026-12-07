// Bank-notification parsing. The "samples" group holds the user's real
// notifications; every other text is invented. OTP dropping, masking and
// de-duplication happen on the Android side and are tested in
// android/app/src/test (./gradlew :app:testDebugUnitTest).

import 'package:flutter_test/flutter_test.dart';
import 'package:gelir_cixar/data/enums.dart';
import 'package:gelir_cixar/features/bank_notify/bank_bridge.dart';
import 'package:gelir_cixar/features/bank_notify/bank_controller.dart';
import 'package:gelir_cixar/features/bank_notify/bank_parser.dart';

const String wallet = 'com.google.android.apps.walletnfcrel';
const String bank = 'test.bank';

ParsedNotification parse(String text, {String title = 'Bank', String package = bank}) =>
    parseNotification(package, title, text);

const String busText =
    'Bus No. 135\nFare: 0.60 AZN\nPayment date: 06.12.2026 12:44\nBalance: 2.58 AZN';
const String cardToCard = 'PAN: ••0042\nAmount: 15.4 AZN\nTransfer from ABB\n'
    'Balance: 28.78 AZN\nRemaining transfer limit for today: 4 transfers';

BankItem item(String id, String package, String title, String text, DateTime time) => BankItem(
    id: id, packageName: package, label: package, title: title, text: text, time: time);

void main() {
  test('a masked number next to a currency is not read as an amount', () {
    expect(parse('Payment ••5678 AZN').amount, isNull);
    expect(parse('Payment 12.50 AZN, card ••5678').amount, 1250);
  });

  group('samples', () {
    test('Google Wallet: merchant title, expense, card', () {
      for (final (String title, TransportMode mode, String? station) in <(String, TransportMode, String?)>[
        ('TP BUS', TransportMode.bus, null),
        ('TP METRO', TransportMode.metro, null),
        ('İnşaatçılar Metrosu', TransportMode.metro, 'İnşaatçılar'),
      ]) {
        final ParsedNotification p =
            parse('AZN 0.60 with Birbank Cashback ••0042', title: title, package: wallet);
        expect(p.amount, 60, reason: title);
        expect(p.currency, Currency.azn);
        expect(p.direction, TxType.expense);
        expect(p.last4, '0042');
        expect(p.merchant, title);
        expect(p.transportMode, mode);
        expect(p.routeCode, station);
      }
    });

    test('bus fare with its payment date; the balance is not the amount', () {
      final ParsedNotification p = parse(busText, title: 'Transport payment');
      expect(p.amount, 60);
      expect(p.direction, TxType.expense);
      expect(p.transportMode, TransportMode.bus);
      expect(p.routeCode, '135');
      expect(p.date, DateTime(2026, 12, 6, 12, 44));
    });

    test('metro station', () {
      final ParsedNotification p = parse(
        'Inshaatchilar station\nFare: 0.60 AZN\nPayment date: 06.12.2026 12:34\nBalance: 3.18 AZN',
        title: 'Transport payment',
      );
      expect(p.amount, 60);
      expect(p.transportMode, TransportMode.metro);
      expect(matchStation(p.routeCode!, <String>['Nizami', 'İnşaatçılar']), 'İnşaatçılar');
      expect(matchStation('Unknown', <String>['Nizami']), isNull);
    });

    test('card to card is incoming and may be an own transfer', () {
      final ParsedNotification p = parse(cardToCard, title: 'Card to Card');
      expect(p.amount, 1540);
      expect(p.direction, TxType.income);
      expect(p.transferFrom, 'ABB');
      expect(p.last4, '0042');
    });

    test('bonus, gift, ticket and survey messages are not transactions', () {
      for (final (String title, String text) in <(String, String)>[
        ('+2 bonuses 🎉', 'You earned 2 bonuses for a 2 ₼ payment.'),
        (
          'Your gift is waiting!',
          'To claim your gift, open the corresponding box in "Magic Calendar" by the end of the day'
        ),
        ('Aktiv Bakıkart bileti', ''),
        ('Sorğu', 'BakıKart ilə bağlı sorğuda iştirak edin'),
      ]) {
        final ParsedNotification p = parse(text, title: title);
        expect(p.isTransaction, isFalse, reason: title);
        expect(p.amount, isNull, reason: title);
      }
    });
  });

  group('generic', () {
    test('amount formats', () {
      for (final (String text, int minor, Currency currency) in <(String, int, Currency)>[
        ('Ödəniş 12.50 AZN', 1250, Currency.azn),
        ('Ödəniş 12,50 ₼', 1250, Currency.azn),
        ('Ödəniş 1 234.50 AZN', 123450, Currency.azn),
        ('Ödəniş 1,234.50 AZN', 123450, Currency.azn),
        ('Ödəniş 1.234,50 AZN', 123450, Currency.azn),
        (r'Purchase $7', 700, Currency.usd),
        ('Оплата EUR 3.20', 320, Currency.eur),
      ]) {
        final ParsedNotification p = parse(text);
        expect(p.amount, minor, reason: text);
        expect(p.currency, currency, reason: text);
        expect(p.direction, TxType.expense, reason: text);
      }
    });

    test('balances are skipped', () {
      expect(parse('Ödəniş: 5.00 AZN. Balans: 100.00 AZN').amount, 500);
      expect(parse('Qalıq 100.00 AZN\nMədaxil 20.00 AZN').amount, 2000);
      expect(parse('Остаток 100.00 AZN').amount, isNull);
    });

    test('unsure means unrecognised', () {
      for (final String text in <String>[
        'Ödəniş 10.00 AZN və 12.00 AZN',
        'Ödəniş 1,234 AZN',
        'Ödəniş 1 000 AZN',
        'Ödəniş 12.50 AZN rədd edildi',
        'Insufficient funds for 12.50 AZN payment',
        'Kart *1234, saat 12:30',
        '12.50',
      ]) {
        expect(parse(text).amount, isNull, reason: text);
      }
    });

    test('direction', () {
      expect(parse('+25.00 AZN').direction, TxType.income);
      expect(parse('-25.00 AZN').direction, TxType.expense);
      expect(parse('Mədaxil 25.00 AZN').direction, TxType.income);
      expect(parse('25.00 AZN').direction, isNull);
      expect(parse('Market - 25.00 AZN').direction, isNull);
      expect(parse('Ödəniş qaytarıldı 25.00 AZN').direction, isNull);
      expect(parse('Ödəniş +25.00 AZN').direction, isNull);
    });

    test('merchant and card', () {
      final ParsedNotification p = parse('Alış 9.90 AZN\nBRAVO MARKET BAKU AZE\nKart ••4321');
      expect(p.merchant, 'BRAVO MARKET BAKU');
      expect(p.last4, '4321');
    });
  });

  group('payment time and doubles', () {
    final DateTime posted = DateTime(2026, 12, 6, 12, 45);

    test('an implausible date in the text is ignored', () {
      expect(paymentTime(ParsedNotification(date: DateTime(2026, 12, 6, 12, 44)), posted),
          DateTime(2026, 12, 6, 12, 44));
      expect(paymentTime(ParsedNotification(date: DateTime(2020)), posted), posted);
    });

    test('same amount from two apps within minutes is flagged, never within one', () {
      const String text = 'AZN 0.60 with Birbank Cashback ••0042';
      final Map<String, String> d = possibleDoubles(<BankItem>[
        item('w1', wallet, 'TP BUS', text, posted),
        item('w2', wallet, 'TP BUS', text, posted.add(const Duration(minutes: 1))),
        item('b', bank, 'Transport payment', busText, posted),
        item('late', bank, 'Bank', 'Ödəniş 0.60 AZN', posted.add(const Duration(hours: 2))),
        item('promo', 'x', '+2 bonuses', 'You earned 2 bonuses for a 2 ₼ payment.', posted),
      ]);
      expect(d.keys, unorderedEquals(<String>['w1', 'w2', 'b']));
      expect(d['b'], wallet);
      expect(d['w1'], bank);
    });
  });
}
