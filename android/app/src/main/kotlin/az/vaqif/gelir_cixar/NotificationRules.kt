package az.vaqif.gelir_cixar

import java.security.MessageDigest
import java.text.Normalizer
import java.util.Locale

/// Privacy and queue rules for bank-notification reading. Plain Kotlin with no
/// Android imports, so src/test covers it on the JVM. Everything here runs
/// BEFORE anything is written to disk.
object NotificationRules {
    const val MAX_ITEMS = 100
    const val MAX_AGE_MS = 30L * 24 * 60 * 60 * 1000
    const val MAX_SEEN = 300
    const val MAX_TEXT = 1000
    private const val REPOST_WINDOW_MS = 5_000L

    /// Longest piece of one notification field that is looked at.
    private const val MAX_INPUT = 5_000
    private const val MAX_TITLE = 200
    private const val MAX_LABEL = 60

    // Android runs these patterns on ICU and the unit tests on the JVM: keep
    // them to syntax both share.
    private val invisible = Regex("\\p{Cf}|(?!\\n)\\p{Cc}")

    /// At most [max] chars, never half a surrogate pair.
    private fun cut(s: String, max: Int): String =
        if (s.length <= max) s else s.substring(0, if (s[max - 1].isHighSurrogate()) max - 1 else max)

    /// Bounded, with full-width look-alikes made plain and invisible or
    /// direction-changing characters removed, so none of them can hide a
    /// keyword or a card number, or reorder what the user reads.
    private fun clean(s: String): String = invisible.replace(
        Normalizer.normalize(cut(s, MAX_INPUT), Normalizer.Form.NFKC).replace('\t', ' '),
        "",
    )

    /// An app name as stored for the settings list.
    fun label(name: String): String = cut(clean(name).replace('\n', ' ').trim(), MAX_LABEL)

    /// Lower case with Azerbaijani letters folded to ASCII.
    private fun fold(s: String): String = s.lowercase(Locale.ROOT)
        .replace("̇", "")
        .replace("​", "")
        .replace('ə', 'e').replace('ı', 'i').replace('ö', 'o').replace('ü', 'u')
        .replace('ç', 'c').replace('ş', 's').replace('ğ', 'g').replace('ё', 'е')

    // QR payments are not one-time codes.
    private val qrCode = Regex("qr[ -]?(kod|code|код)\\p{L}*")

    // One-time, login and 3-D Secure codes in az / en / ru. Deliberately
    // broad: losing a payment notification is cheaper than storing a code.
    private val sensitive = Regex(
        "(?<![\\p{L}\\p{N}])(" +
            "otp|3[ -]?ds|3[ -]?d[ -]?secure|3-d(?!\\p{L})|" +
            "kod|code|passcode|код|shifre|секретн|tek ?istifadelik|" +
            "parol|password|sifre|пароль|" +
            "pin(?!\\p{L})|пин(?!\\p{L})|cvv|cvc|" +
            "one[ -]?time|birdefelik|одноразов|" +
            "verification|verify|authenticat|to confirm|" +
            "tesdiq\\p{L}* ucun|tesdiq (nomre|reqem)|gizli (nomre|reqem)|daxil olmaq ucun|giris ucun|для подтверждения|для входа|" +
            "do not share|don't share|never share|hec kim|paylasmayin|никому" +
            ")",
    )

    fun isSensitive(text: String): Boolean {
        val folded = qrCode.replace(fold(text), " ")
        return sensitive.containsMatchIn(folded) || hasLikelyCode(folded)
    }

    // Wordings that avoid the words above still have to carry the number: 4-8
    // digits (or 3+3) standing alone, not part of a date, time or amount.
    private val bareNumber = Regex(
        "(?<![\\p{L}\\p{N}*•#+])(?<!\\d[.,:/-])(?:\\d{3}[ -]\\d{3}|\\d{4,8})" +
            "(?![\\p{L}\\p{N}*•]|[.,:/-]\\d| \\d{3}(?!\\d))",
    )
    private const val CURRENCY = "(?:azn|usd|eur|rub|try|tl(?!\\p{L})|man(?:at)?(?!\\p{L})|руб|₼|\\$|€|₽|₺)"
    private val currencyBefore = Regex("$CURRENCY ?[+-]?$")
    private val currencyAfter = Regex("^ ?$CURRENCY")
    private val cardBefore = Regex("(?:card|kart\\p{L}*|карт\\p{L}*|ending(?: in)?|pan)[ .:]*$")
    private val money = Regex("\\d ?$CURRENCY|$CURRENCY ?[+-]?\\d")

    // Asking the user to do something with the number.
    private val asksForIt = Regex(
        "(?<!\\p{L})(?:enter(?!\\p{L})|use(?!\\p{L})|confirm(?!ed)|approve(?!d)|authori[sz]e(?!d)|" +
            "to complete|complete your|log[ -]?in|sign[ -]?in|secure|secret|activat|regist|is your|" +
            "tesdiq(?!lendi|lenib|edildi)|daxil edin|daxil ol(?!du|ub)|yazin|istifade edin|giris|" +
            "gizli|qeydiyyat|aktivles|введ|подтверд|вход|войти|секрет|активац|регистрац)",
    )

    /// A likely one-time code: such a number in a message that asks for it, has
    /// no amount at all, or puts it alone in the title or on a line.
    private fun hasLikelyCode(folded: String): Boolean {
        val lines = hideLongNumbers(folded).split('\n')
        val text = lines.joinToString("\n")
        val codeIsEnough = !money.containsMatchIn(text) || asksForIt.containsMatchIn(text)
        return lines.any { line ->
            bareNumber.findAll(line).any { m ->
                val before = line.substring(0, m.range.first)
                val after = line.substring(m.range.last + 1)
                val year = m.value.length == 4 && m.value.toInt() in 1990..2099
                !year &&
                    !currencyBefore.containsMatchIn(before) &&
                    !currencyAfter.containsMatchIn(after) &&
                    !cardBefore.containsMatchIn(before) &&
                    (codeIsEnough || (before + after).none { it.isLetterOrDigit() })
            }
        }
    }

    private const val SEP = "[ \\u00A0\\u202F-]"

    // Repetition is bounded: the JVM and some engines recurse once per group.
    // Digit groups joined by single spaces / dashes. A group followed by a
    // decimal part or a clock time is an amount or time, not part of a number.
    private val digitRun = Regex("\\d+(?:$SEP(?!\\d+[.,:]\\d)\\d+){0,60}")
    private val longGroup = Regex("\\d{7,}")
    private val decimals = Regex("^[.,]\\d{1,2}(?!\\d)")

    private fun keepLast4(digits: String) = "••" + digits.takeLast(4)

    private const val DASH = "\\-\\u2010-\\u2015\\u2212"
    private const val HIDDEN = "[*•●·∙#xXхХ]"

    // Partly hidden card numbers such as 400000******0042: the bank prefix goes too.
    private val partialPan = Regex(
        "(?<!\\d)(?<!\\d[.,])\\d{4}(?:[ $DASH]?\\d{1,4}){0,2}[ $DASH]?$HIDDEN{2}" +
            "[*•●·∙#xXхХ $DASH]*(\\d{4})(?!\\d)",
    )

    // Card numbers grouped with dots, slashes, long dashes or double spaces.
    private val groupedPan = Regex("(?<!\\d)(?:\\d{4}[ ._/$DASH]{1,3}){3}\\d{1,7}(?!\\d|[.,:]\\d)")

    // Azerbaijani IBAN, whose account part may contain letters.
    private val azIban = Regex(
        "(?<![A-Za-z])AZ\\d{2}[ -]?[A-Z]{4}(?:[ -]?[A-Z0-9]){20}(?![A-Z0-9])",
        RegexOption.IGNORE_CASE,
    )

    /// Hides card, account, IBAN and phone numbers, keeping the last 4 digits.
    fun mask(text: String): String {
        var out = azIban.replace(text) { m ->
            val iban = m.value.filter { it.isLetterOrDigit() }
            iban.take(8) + "••" + iban.takeLast(4)
        }
        out = partialPan.replace(out) { "••" + it.groupValues[1] }
        out = groupedPan.replace(out) { m -> keepLast4(m.value.filter { it.isDigit() }) }
        return maskRuns(out)
    }

    /// Takes card and account numbers out before looking for codes.
    private fun hideLongNumbers(text: String): String {
        val cards = groupedPan.replace(partialPan.replace(azIban.replace(text, "••"), "••"), "••")
        return digitRun.replace(cards) { run -> if (run.value.count { it.isDigit() } >= 10) "••" else run.value }
    }

    private fun maskRuns(text: String): String = digitRun.replace(text) { run ->
        val digits = run.value.filter { it.isDigit() }
        if (digits.length >= 12) {
            keepLast4(digits)
        } else {
            longGroup.replace(run.value) { g ->
                val rest = text.substring(run.range.first + g.range.last + 1)
                // "1234567.00" is money.
                if (g.value.length <= 9 && decimals.containsMatchIn(rest)) g.value else keepLast4(g.value)
            }
        }
    }

    data class Content(val title: String, val text: String)

    /// What may be stored for a notification, or null when it must be dropped.
    fun sanitize(title: String, body: String, vararg extra: String): Content? {
        val head = clean(title).trim()
        val text = clean(body).trim()
        if (head.isEmpty() && text.isEmpty()) return null
        if (isSensitive((listOf(head, text) + extra.map(::clean)).joinToString("\n"))) return null
        return Content(cut(mask(head), MAX_TITLE), cut(mask(text), MAX_TEXT))
    }

    /// A remembered notification: a hash only, never its text.
    data class Seen(val hash: String, val key: String, val whenMs: Long, val at: Long)

    fun hash(packageName: String, content: Content): String =
        digest("$packageName\n${content.title}\n${content.text}")

    fun digest(value: String): String =
        MessageDigest.getInstance("SHA-256")
            .digest(value.toByteArray(Charsets.UTF_8))
            .joinToString("") { "%02x".format(it) }

    /// Only a re-post or update of the SAME notification is a duplicate: same
    /// key and text, with the same `when` or within a few seconds. Equal text
    /// alone never is: two identical bus fares are two payments.
    fun isDuplicate(seen: List<Seen>, next: Seen): Boolean = seen.any {
        it.hash == next.hash &&
            it.key == next.key &&
            ((next.whenMs > 0 && it.whenMs == next.whenMs) || next.at - it.at < REPOST_WINDOW_MS)
    }

    /// Drops expired entries and keeps the newest [max]; [items] is oldest first.
    fun <T> bound(items: List<T>, now: Long, max: Int = MAX_ITEMS, time: (T) -> Long): List<T> =
        items.filter { now - time(it) < MAX_AGE_MS }.takeLast(max)
}
