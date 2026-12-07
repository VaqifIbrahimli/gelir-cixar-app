/// Pure-Dart reading of a bank notification. Known formats are in
/// [bankRules]; everything else goes through generic az / en / ru heuristics,
/// which leave a field null rather than guess.
library;

import '../../data/enums.dart';

class ParsedNotification {
  const ParsedNotification({
    this.amount,
    this.currency,
    this.direction,
    this.merchant,
    this.last4,
    this.date,
    this.transportMode,
    this.routeCode,
    this.transferFrom,
    this.isTransaction = true,
  });

  /// Minor units; null when not recognised. Set together with [currency].
  final int? amount;
  final Currency? currency;

  /// [TxType.income] or [TxType.expense]; null when unknown.
  final TxType? direction;
  final String? merchant;
  final String? last4;

  /// Payment date written in the text.
  final DateTime? date;
  final TransportMode? transportMode;

  /// Bus route code, or a metro station name as written.
  final String? routeCode;

  /// Incoming money that may come from the user's own card at this sender:
  /// the confirm step offers a transfer as well as income.
  final String? transferFrom;

  /// False for known advertising and information messages.
  final bool isTransaction;
}

/// A format known from real samples. Rules match on content where the app's
/// package name is not known for certain.
abstract class BankRule {
  const BankRule();

  /// Null when this is not the rule's format.
  ParsedNotification? parse(String packageName, String title, String text);
}

/// Add per-bank rules here, with the sample in test/bank_parser_test.dart.
const List<BankRule> bankRules = <BankRule>[
  _NotATransactionRule(),
  _GoogleWalletRule(),
  _TransportPaymentRule(),
  _CardToCardRule(),
];

ParsedNotification parseNotification(String packageName, String title, String text) {
  for (final BankRule rule in bankRules) {
    final ParsedNotification? p = rule.parse(packageName, title, text);
    if (p != null) return p;
  }
  return _generic('$title\n$text');
}

/// Bank advertising, bonus and ticket messages.
class _NotATransactionRule extends BankRule {
  const _NotATransactionRule();

  static final RegExp _known = RegExp(
    r'you earned \d+ bonus|your gift is waiting|claim your gift|aktiv bakikart bileti',
  );

  @override
  ParsedNotification? parse(String packageName, String title, String text) {
    final String all = _fold('$title\n$text');
    final bool survey = all.contains('sorgu') && all.contains('bakikart') && _amounts(text).isEmpty;
    return survey || _known.hasMatch(all) ? const ParsedNotification(isTransaction: false) : null;
  }
}

/// Google Wallet: the title is the merchant, the text
/// `AZN 0.60 with <card name> ••0042`.
class _GoogleWalletRule extends BankRule {
  const _GoogleWalletRule();

  static const String package = 'com.google.android.apps.walletnfcrel';

  static final RegExp _text = RegExp(
    r'^\s*(AZN|USD|EUR|RUB|TRY|₼|\$|€)\s?(\d[\d.,  ]*\d|\d)\s+with\s+.*?[•*·]{2,}\s?(\d{4})\s*$',
  );

  @override
  ParsedNotification? parse(String packageName, String title, String text) {
    if (packageName != package) return null;
    final Match? m = _text.firstMatch(text);
    final int? amount = m == null ? null : _minor(m[2]!);
    if (amount == null) return null;
    final String merchant = title.trim();
    final String folded = _fold(merchant);
    final Match? station = RegExp(r'^(.+?)\s+metrosu$', caseSensitive: false).firstMatch(merchant);
    final TransportMode? mode = folded == 'tp bus'
        ? TransportMode.bus
        : folded == 'tp metro' || station != null
            ? TransportMode.metro
            : null;
    return ParsedNotification(
      amount: amount,
      currency: _currencyOf(m![1]!),
      direction: TxType.expense,
      merchant: merchant.isEmpty ? null : merchant,
      last4: m[3],
      transportMode: mode,
      routeCode: station?[1],
    );
  }
}

/// "Transport payment": bus number or metro station, fare and payment date.
class _TransportPaymentRule extends BankRule {
  const _TransportPaymentRule();

  static final RegExp _fare = RegExp(r'^Fare:\s*([\d.,]+)\s*(AZN|₼)\s*$', multiLine: true);
  static final RegExp _date = RegExp(
    r'^Payment date:\s*(\d{2})\.(\d{2})\.(\d{4})\s+(\d{2}):(\d{2})',
    multiLine: true,
  );

  @override
  ParsedNotification? parse(String packageName, String title, String text) {
    if (title.trim().toLowerCase() != 'transport payment') return null;
    final Match? fare = _fare.firstMatch(text);
    final int? amount = fare == null ? null : _minor(fare[1]!);
    if (amount == null) return null;
    final String first = text.trimLeft().split('\n').first.trim();
    final String? bus = RegExp(r'^Bus No\.?\s*(\w{1,6})$').firstMatch(first)?[1];
    final String? station = RegExp(r'^(.+?)\s+station$').firstMatch(first)?[1];
    final Match? d = _date.firstMatch(text);
    return ParsedNotification(
      amount: amount,
      currency: Currency.azn,
      direction: TxType.expense,
      merchant: first,
      date: d == null
          ? null
          : DateTime(int.parse(d[3]!), int.parse(d[2]!), int.parse(d[1]!), int.parse(d[4]!),
              int.parse(d[5]!)),
      transportMode: bus != null
          ? TransportMode.bus
          : station != null
              ? TransportMode.metro
              : null,
      routeCode: bus ?? station,
    );
  }
}

/// Incoming "Card to Card".
class _CardToCardRule extends BankRule {
  const _CardToCardRule();

  static final RegExp _amount =
      RegExp(r'^Amount:\s*([\d.,]+)\s*(AZN|USD|EUR|₼)\s*$', multiLine: true);
  static final RegExp _from = RegExp(r'^Transfer from\s+(.+)$', multiLine: true);

  @override
  ParsedNotification? parse(String packageName, String title, String text) {
    if (title.trim().toLowerCase() != 'card to card') return null;
    final Match? m = _amount.firstMatch(text);
    final int? amount = m == null ? null : _minor(m[1]!);
    final Match? from = _from.firstMatch(text);
    if (amount == null || from == null) return null;
    final String sender = from[1]!.trim();
    return ParsedNotification(
      amount: amount,
      currency: _currencyOf(m![2]!),
      direction: TxType.income,
      merchant: 'Transfer from $sender',
      last4: _last4Of(text),
      transferFrom: sender,
    );
  }
}

const Map<String, String> _folded = <String, String>{
  'Ə': 'e', 'ə': 'e', 'İ': 'i', 'I': 'i', 'ı': 'i', 'Ö': 'o', 'ö': 'o', 'Ü': 'u', 'ü': 'u', //
  'Ç': 'c', 'ç': 'c', 'Ş': 's', 'ş': 's', 'Ğ': 'g', 'ğ': 'g', 'Ё': 'е', 'ё': 'е',
};

String _fold(String s) =>
    s.replaceAllMapped(RegExp('[ƏəİIıÖöÜüÇçŞşĞğЁё]'), (Match m) => _folded[m[0]]!).toLowerCase();

/// Metro station as the app's catalogue writes it: "Inshaatchilar" is
/// "İnşaatçılar". Null when no station matches.
String? matchStation(String name, Iterable<String> stations) {
  String key(String s) => _fold(s).replaceAll('sh', 's').replaceAll('ch', 'c').trim();
  final String wanted = key(name);
  return stations.where((String s) => key(s) == wanted).firstOrNull;
}

RegExp _words(String alternatives) => RegExp('(?<![\\p{L}])(?:$alternatives)', unicode: true);

/// Declined payments and reminders have no transaction to book.
final RegExp _noAmountHere = _words(
  'redd edil|ugursuz|imtina|kifayet|bas tutmadi|declined|failed|unsuccessful|insufficient|rejected|'
  'отклон|недостаточно|не выполнен|отказ|son odenis tarixi|xatirlat|xatirlad|etmelisiniz|напомина|'
  'reminder|due date',
);

/// An amount introduced by one of these is not the transaction amount.
final RegExp _notTheAmount = _words(
  'balans|balance|qaliq|movcud|istifade edile bilen|available|limit|остаток|баланс|доступн|'
  'komissiya|commission|fee(?!\\p{L})|комисси|cashback|kesbek|keshbek|кэшбэк|кешбэк|bonus|бонус|borc|minimal',
);

final RegExp _expense = _words(
  'odenis|odenildi|alis|xerc|mexaric|cixaris|tutuldu|silindi|purchase|payment|spent|paid|'
  'withdrawal|debited|покупка|оплата|списание|снятие',
);

final RegExp _income = _words(
  'medaxil|daxil oldu|daxil olub|artirildi|qaytarildi|qaytarilma|maas|received|credited|incoming|'
  'refund|deposit|salary|зачисление|поступление|пополнение|возврат',
);

const String _space = '[   ]';

/// Grouped with decimals, grouped without (ambiguous), or plain.
final RegExp _number = RegExp(
  '(?<![\\d.,•])(?:' // "••5678" is a masked number, not money.
  '\\d{1,3}(?:,\\d{3})+\\.\\d{2}|'
  '\\d{1,3}(?:\\.\\d{3})+,\\d{2}|'
  '\\d{1,3}(?:$_space\\d{3})+(?:[.,]\\d{1,2})?|'
  '\\d{1,3}(?:[.,]\\d{3})+|'
  '\\d+(?:[.,]\\d{1,2})?'
  ')(?![.,]?\\d)',
);

final RegExp _currencyAfter = RegExp(
  '^$_space?(₼|\\\$|€|₽|₺|(?:AZN|USD|EUR|RUB|TRY|TL|manat|man|руб)(?!\\p{L}))',
  caseSensitive: false,
  unicode: true,
);

final RegExp _currencyBefore = RegExp(
  '(₼|\\\$|€|₽|₺|(?<!\\p{L})(?:AZN|USD|EUR|RUB|TRY))$_space?\$',
  caseSensitive: false,
  unicode: true,
);

/// A sign glued to the number or its currency, not a dash between words.
final RegExp _sign = RegExp('(?:^|[\\s(:])([+\\-−])\$');

Currency _currencyOf(String token) => switch (token.toLowerCase()) {
      'usd' || r'$' => Currency.usd,
      'eur' || '€' => Currency.eur,
      'rub' || '₽' || 'руб' => Currency.rub,
      'try' || 'tl' || '₺' => Currency.tryLira,
      _ => Currency.azn,
    };

/// Minor units of a matched number, or null when its separators are ambiguous.
int? _minor(String raw) {
  final Match? decimals = RegExp(r'[.,](\d{1,2})$').firstMatch(raw);
  final String whole = decimals == null ? raw : raw.substring(0, decimals.start);
  // "1,234" and "1 000" without decimals may be two different things.
  if (decimals == null && RegExp(r'\D').hasMatch(whole)) return null;
  final String digits = whole.replaceAll(RegExp(r'\D'), '');
  if (digits.isEmpty || digits.length > 10) return null;
  final int value = int.parse(digits) * 100 + int.parse((decimals?[1] ?? '').padRight(2, '0'));
  return value > 0 ? value : null;
}

typedef _Money = ({int? minor, Currency currency, TxType? sign, bool excluded});

/// Every number written with a currency.
List<_Money> _amounts(String text) {
  final List<_Money> out = <_Money>[];
  int consumed = 0; // End of the previous amount with its currency.
  for (final Match m in _number.allMatches(text)) {
    if (m.start < consumed) continue;
    String before = text.substring(consumed, m.start);
    final Match? after = _currencyAfter.firstMatch(text.substring(m.end));
    final Match? prefix = _currencyBefore.firstMatch(before);
    final String? token = after?[1] ?? prefix?[1];
    if (token == null) continue;

    String? sign = _sign.firstMatch(before)?[1];
    if (prefix != null) {
      before = before.substring(0, prefix.start);
      sign ??= _sign.firstMatch(before)?[1];
    }
    final String context = _fold(before.length > 40 ? before.substring(before.length - 40) : before);
    out.add((
      minor: _minor(m[0]!),
      currency: _currencyOf(token),
      sign: sign == null ? null : (sign == '+' ? TxType.income : TxType.expense),
      excluded: _notTheAmount.hasMatch(context),
    ));
    consumed = m.end + (after?.end ?? 0);
  }
  return out;
}

/// The single card or account ending written as ••1234 / ****1234.
String? _last4Of(String text) {
  final Set<String> found = RegExp(r'(?:\*|•|[xX]{2})[*•xX ]*(\d{4})(?!\d)')
      .allMatches(text)
      .map((Match m) => m[1]!)
      .toSet();
  return found.length == 1 ? found.single : null;
}

String? _merchantOf(String text) {
  final Match? labelled = RegExp(
    r'^\s*(?:merchant|terminal|obyekt|mağaza|yer|место)\s*:\s*(.+)$',
    caseSensitive: false,
    multiLine: true,
  ).firstMatch(text);
  // Card-terminal style: "BRAVO MARKET BAKU AZE" on its own line.
  final Match? line = labelled ??
      RegExp(r"^([A-Z0-9][A-Z0-9 .&'*/\-]{2,50}?)[ ,]+(?:AZE|AZ)\s*$", multiLine: true).firstMatch(text);
  final String? name = line?[1]?.trim();
  if (name == null || name.isEmpty) return null;
  return name.length > 60 ? name.substring(0, 60) : name;
}

ParsedNotification _generic(String text) {
  final String? last4 = _last4Of(text);
  final String folded = _fold(text);
  if (_noAmountHere.hasMatch(folded)) return ParsedNotification(last4: last4);

  final List<_Money> candidates = _amounts(text).where((_Money a) => !a.excluded).toList();
  // Several different amounts: do not pick one.
  final bool one = candidates.isNotEmpty &&
      candidates.every((_Money a) =>
          a.minor != null && a.minor == candidates.first.minor && a.currency == candidates.first.currency);

  final bool out = _expense.hasMatch(folded);
  final bool into = _income.hasMatch(folded);
  final TxType? byWords = out == into ? null : (out ? TxType.expense : TxType.income);
  final TxType? bySign = one ? candidates.first.sign : null;
  final TxType? direction = bySign == null
      ? byWords
      : (byWords == null && !(out && into)) || byWords == bySign
          ? bySign
          : null;

  return ParsedNotification(
    amount: one ? candidates.first.minor : null,
    currency: one ? candidates.first.currency : null,
    direction: direction,
    merchant: _merchantOf(text),
    last4: last4,
  );
}
