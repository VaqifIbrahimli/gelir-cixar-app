package az.vaqif.gelir_cixar

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

// Run: cd android && ./gradlew :app:testDebugUnitTest
// Texts are invented unless a test says it uses the user's samples.
class NotificationRulesTest {
    @Test
    fun codesAreDropped() {
        listOf(
            "Your OTP is 123456",
            "3D Secure: 123456",
            "3-D Secure təsdiqi 4821",
            "Təsdiq kodu: 5521. Məbləğ 12.50 AZN",
            "TƏSDİQ KODU 5521",
            "Birdəfəlik şifrəniz 902114",
            "Parol: 88213",
            "Kodunuz 1234",
            "Your verification code is 99812",
            "PIN: 4821",
            "Daxil olmaq üçün 4821 yazın",
            "Код подтверждения 4411",
            "Никому не сообщайте: 4411",
            "Пароль для входа 12345",
        ).forEach { assertNull(it, NotificationRules.sanitize("Bank", it)) }
    }

    @Test
    fun codeHiddenInAnotherFieldDropsTheWholeNotification() {
        assertNull(NotificationRules.sanitize("Kod: 1234", "12.50 AZN"))
        assertNull(NotificationRules.sanitize("Bank", "12.50 AZN", "OTP 1234"))
    }

    @Test
    fun paymentsAreKept() {
        listOf(
            "Ödəniş: 12.50 AZN, BRAVO. Balans: 100.00 AZN",
            "QR kod ilə ödəniş 3.00 AZN",
            "Mədaxil +250.00 AZN",
            "Покупка 5.00 AZN, остаток 20.00 AZN",
            "Kapital: 7.00 AZN shopping",
        ).forEach { assertNotNull(it, NotificationRules.sanitize("Bank", it)) }
        assertNull(NotificationRules.sanitize(" ", ""))
    }

    @Test
    fun longNumbersAreMasked() {
        assertEquals("Kart ••5678", NotificationRules.mask("Kart 4169 7388 1234 5678"))
        assertEquals("Kart ••5678", NotificationRules.mask("Kart 4169-7388-1234-5678"))
        assertEquals("Kart ••5678 12.50 AZN", NotificationRules.mask("Kart 4000008812345678 12.50 AZN"))
        assertEquals("AZ21NABZ••1944", NotificationRules.mask("AZ21NABZ00000000137010001944"))
        assertEquals("Hesab ••4567", NotificationRules.mask("Hesab 1234567"))
        assertEquals("+••4567", NotificationRules.mask("+994 50 123 45 67"))
        assertEquals("PAN: ••0042", NotificationRules.mask("PAN: 400000******0042"))
        assertEquals("••0042", NotificationRules.mask("4169 73** **** 0042"))
    }

    @Test
    fun amountsDatesAndShortNumbersSurviveMasking() {
        listOf(
            "1 234.50 AZN",
            "1 234 567,50 ₼",
            "1234567.00 AZN",
            "12.50 AZN *1234",
            "07.12.2026 14:30",
            "AZN 0.60 with Birbank Cashback ••0042",
        ).forEach { assertEquals(it, NotificationRules.mask(it)) }
    }

    @Test
    fun codesWithoutObviousKeywordsAreDropped() {
        listOf(
            "Bank" to "Əməliyyatı təsdiqləmək üçün 482913",
            "Bank" to "Girişi təsdiqləyin: 4821",
            "Bank" to "25.00 AZN ödəniş. Təsdiqləmək üçün 482913 daxil edin",
            "Bank" to "Təsdiq nömrəsi: 482913",
            "Bank" to "Use 482913 to complete your purchase of 25.00 AZN",
            "Bank" to "Enter 482913 to approve the payment of 12 AZN",
            "Bank" to "482913 is your secure number",
            "Bank" to "Your login: 482 913",
            "Bank" to "G-482913",
            "Bank" to "Введите 482913 для оплаты 25.00 AZN",
            "Bank" to "Подтвердите операцию: 482913",
            "Bank" to "482913",
            "482913" to "25.00 AZN, ALIEXPRESS",
            "482-913" to "ALIEXPRESS 25.00 AZN",
            "Bank" to "25.00 AZN ALIEXPRESS\n482913",
            "Bank" to "k\u200Cod 4821",
            "Bank" to "\uFF2F\uFF34\uFF30 482913",
            "Bank" to "Shifre: 482913",
            "ASAN" to "Sizin nömrəniz 48291377",
        ).forEach { (title, body) -> assertNull("$title | $body", NotificationRules.sanitize(title, body)) }
    }

    @Test
    fun paymentsWithOtherNumbersAreKept() {
        listOf(
            "Ödəniş 12.50 AZN, kart *1234, BRAVO. Balans: 1500 AZN",
            "Payment confirmed: 25.00 AZN. Ref 123456",
            "Əməliyyat təsdiqləndi: 8.00 AZN, çek 554433",
            "Mədaxil 2500 AZN, hesabınıza daxil oldu",
            "Card ending 0042: purchase 5.00 AZN on 2026-12-06 12:44",
            "AZN 1500 credited to 4169 7388 1234 5678. Use your card abroad",
            "Покупка 5.00 AZN, карта *0042, 06.12.2026",
            "Enter the draw: spend 1000 AZN before 31 December 2026",
            "Alış: 12.50 AZN" + "\nBRAVO MARKET BAKU AZE" + "\nKart: 4***1234" + "\nBalans: 100.00 AZN" + "\n06.12.26 12:44",
            "Pul vəsaiti daxil edildi: 20.00 AZN. Terminal 123456",
            "Оплата 5.00 AZN. Доступно 1200.50 AZN. Чек 445566",
        ).forEach { assertNotNull(it, NotificationRules.sanitize("Bank", it)) }
    }

    @Test
    fun otherCardAndAccountShapesAreMasked() {
        listOf(
            "4169.7388.1234.5678" to "••5678",
            "4169  7388  1234  5678" to "••5678",
            "4169\u20137388\u20131234\u20135678" to "••5678",
            "4169 7388 **** 5678" to "••5678",
            "40000088****5678" to "••5678",
            "4169-73XX-XXXX-5678" to "••5678",
            "4169 73## #### 5678" to "••5678",
            "4169\u200B7388\u200B1234\u200B5678" to "••5678",
            "AZ21 NABZ 0000 0000 1370 1000 1944" to "AZ21NABZ••1944",
            "AZ21NABZ0000000013701000AB44" to "AZ21NABZ••AB44",
        ).forEach { (raw, masked) ->
            assertEquals(raw, masked, NotificationRules.sanitize("Bank", raw + " 5.00 AZN")!!.text.removeSuffix(" 5.00 AZN"))
        }
    }

    @Test
    fun hostileTextIsBoundedAndCleaned() {
        val huge = "1 ".repeat(500_000)
        val content = NotificationRules.sanitize(huge, huge)!!
        assertTrue(content.title.length <= 200 && content.text.length <= NotificationRules.MAX_TEXT)
        assertEquals("Pay 5 AZN", NotificationRules.sanitize("\u202EPay\u202C\u0000 5 AZN", "x")!!.title)
        // Never cut in the middle of a surrogate pair.
        val emoji = NotificationRules.sanitize("a" + "😀".repeat(200), "x")!!.title
        assertFalse(emoji.last().isHighSurrogate())
    }

    // The user's samples.
    @Test
    fun realSamplesAreKept() {
        listOf(
            "TP BUS" to "AZN 0.60 with Birbank Cashback ••0042",
            "İnşaatçılar Metrosu" to "AZN 0.60 with Birbank Cashback ••0042",
            "Transport payment" to
                "Bus No. 135\nFare: 0.60 AZN\nPayment date: 06.12.2026 12:44\nBalance: 2.58 AZN",
            "Card to Card" to
                "PAN: 400000******0042\nAmount: 15.4 AZN\nTransfer from ABB\nBalance: 28.78 AZN\n" +
                "Remaining transfer limit for today: 4 transfers",
            "+2 bonuses 🎉" to "You earned 2 bonuses for a 2 ₼ payment.",
            "Your gift is waiting!" to
                "To claim your gift, open the corresponding box in \"Magic Calendar\" by the end of the day",
        ).forEach { (title, body) -> assertNotNull(title, NotificationRules.sanitize(title, body)) }
    }

    @Test
    fun onlyTheSameNotificationIsADuplicate() {
        val content = NotificationRules.Content("TP BUS", "AZN 0.60 with Birbank Cashback ••0042")
        val hash = NotificationRules.hash("a.wallet", content)
        val first = NotificationRules.Seen(hash, "key1", 1000, 1000)
        val seen = listOf(first)
        // Re-posted with the same `when`, however late.
        assertTrue(NotificationRules.isDuplicate(seen, first.copy(at = 10_000_000)))
        // Updated at once.
        assertTrue(NotificationRules.isDuplicate(seen, first.copy(whenMs = 2000, at = 2000)))
        // Identical text as another notification, even a moment later: a new payment.
        assertFalse(NotificationRules.isDuplicate(seen, NotificationRules.Seen(hash, "key2", 1000, 1000)))
        // A minute later under a reused key (12:08 and 12:09 are two payments).
        assertFalse(NotificationRules.isDuplicate(seen, first.copy(whenMs = 61_000, at = 61_000)))
        val other = NotificationRules.hash("b.bank", content)
        assertFalse(NotificationRules.isDuplicate(seen, first.copy(hash = other)))
    }

    @Test
    fun queueIsBoundedBySizeAndAge() {
        val now = 100L * 24 * 60 * 60 * 1000
        val fresh = (1..150).map { now - 1000 + it }
        val kept = NotificationRules.bound(listOf(0L) + fresh, now) { it }
        assertEquals(NotificationRules.MAX_ITEMS, kept.size)
        assertEquals(fresh.last(), kept.last())
        assertTrue(NotificationRules.bound(listOf(0L), now) { it }.isEmpty())
    }
}
