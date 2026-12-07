package az.vaqif.gelir_cixar

import android.app.Notification
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification

/// Queues notifications of the apps the user ticked, whether or not Flutter is
/// running. Never logs and never sends anything anywhere.
class BankNotificationListener : NotificationListenerService() {
    override fun onNotificationPosted(sbn: StatusBarNotification?) {
        if (sbn == null) return
        try {
            handle(sbn)
        } catch (e: Exception) {
            // A malformed notification is skipped; nothing is logged.
        } catch (e: StackOverflowError) {
            // Same for one built to exhaust a pattern.
        }
    }

    private fun handle(sbn: StatusBarNotification) {
        val store = BankNotificationStore(this)
        if (!store.enabled || sbn.packageName == packageName) return
        val n = sbn.notification ?: return
        if (n.flags and (Notification.FLAG_GROUP_SUMMARY or Notification.FLAG_ONGOING_EVENT) != 0) return
        if (!store.knowsApp(sbn.packageName)) store.rememberApp(sbn.packageName, label(sbn.packageName))
        // Content is not even read for apps that are not ticked.
        if (!store.isAllowed(sbn.packageName)) return

        val extras = n.extras ?: return
        fun str(key: String) = extras.getCharSequence(key)?.toString().orEmpty()
        val lines = extras.getCharSequenceArray(Notification.EXTRA_TEXT_LINES)?.joinToString("\n").orEmpty()
        val text = str(Notification.EXTRA_TEXT)
        val big = str(Notification.EXTRA_BIG_TEXT)
        val body = big.ifBlank { text.ifBlank { lines } }
        val content = NotificationRules.sanitize(
            str(Notification.EXTRA_TITLE),
            body,
            // Checked for codes too, though not stored.
            text,
            big,
            lines,
            str(Notification.EXTRA_TITLE_BIG),
            str(Notification.EXTRA_SUB_TEXT),
            str(Notification.EXTRA_SUMMARY_TEXT),
            str(Notification.EXTRA_INFO_TEXT),
            n.tickerText?.toString().orEmpty(),
        ) ?: return
        store.add(sbn.packageName, content, sbn.key, n.`when`, sbn.postTime, System.currentTimeMillis())
    }

    private fun label(pkg: String): String = try {
        packageManager.getApplicationLabel(packageManager.getApplicationInfo(pkg, 0)).toString()
    } catch (e: Exception) {
        pkg
    }
}
