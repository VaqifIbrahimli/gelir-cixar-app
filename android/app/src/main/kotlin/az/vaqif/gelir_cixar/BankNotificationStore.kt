package az.vaqif.gelir_cixar

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject
import java.util.UUID

/// App-private store of bank-notification reading: the switch, the apps the
/// user ticked and the queue of items waiting for confirmation. It lives in
/// shared preferences, which are excluded from Android backup, and it is not
/// part of the app's JSON backup. The service and MainActivity both run on the
/// main thread of one process.
class BankNotificationStore(context: Context) {
    private val prefs =
        context.applicationContext.getSharedPreferences("bank_notifications", Context.MODE_PRIVATE)

    val enabled: Boolean get() = prefs.getBoolean(ENABLED, false)

    /// Switching off erases everything.
    fun setEnabled(on: Boolean) {
        if (on) prefs.edit().putBoolean(ENABLED, true).apply() else prefs.edit().clear().commit()
    }

    private fun allowed(): Set<String> = prefs.getStringSet(ALLOWED, emptySet()) ?: emptySet()

    fun isAllowed(packageName: String) = packageName in allowed()

    fun setAllowed(packageName: String, on: Boolean) {
        val next = HashSet(allowed())
        if (on) next.add(packageName) else next.remove(packageName)
        prefs.edit().putStringSet(ALLOWED, next).apply()
        if (!on) saveItems(rawItems().filter { it.getString("package") != packageName })
    }

    private fun appsJson() = JSONObject(prefs.getString(APPS, "{}") ?: "{}")

    fun knowsApp(packageName: String) = appsJson().has(packageName)

    /// Package and label only, so the user can tick the bank apps.
    fun rememberApp(packageName: String, label: String) {
        val apps = appsJson()
        if (apps.length() >= MAX_APPS && !isAllowed(packageName)) return
        prefs.edit().putString(APPS, apps.put(packageName, NotificationRules.label(label)).toString()).apply()
    }

    fun apps(): List<Map<String, Any>> {
        val apps = appsJson()
        val ticked = allowed()
        return apps.keys().asSequence().toList().map {
            mapOf("package" to it, "label" to apps.getString(it), "allowed" to (it in ticked))
        }
    }

    private fun array(key: String): List<JSONObject> {
        val a = JSONArray(prefs.getString(key, "[]") ?: "[]")
        return (0 until a.length()).map { a.getJSONObject(it) }
    }

    private fun rawItems() = array(ITEMS)

    // commit, not apply: a deleted item stays deleted if the process is killed.
    private fun saveItems(items: List<JSONObject>) {
        prefs.edit().putString(ITEMS, JSONArray(items).toString()).commit()
    }

    fun add(
        packageName: String,
        content: NotificationRules.Content,
        key: String,
        whenMs: Long,
        time: Long,
        now: Long,
    ) {
        // The key may hold a tag such as a sender's number: only its hash is kept.
        val next = NotificationRules.Seen(
            NotificationRules.hash(packageName, content),
            NotificationRules.digest(key),
            whenMs,
            now,
        )
        val seen = array(SEEN).map {
            NotificationRules.Seen(it.getString("hash"), it.getString("key"), it.getLong("when"), it.getLong("at"))
        }
        if (NotificationRules.isDuplicate(seen, next)) return
        val kept = NotificationRules.bound(seen + next, now, NotificationRules.MAX_SEEN) { it.at }
        val item = JSONObject()
            .put("id", UUID.randomUUID().toString())
            .put("package", packageName)
            .put("title", content.title)
            .put("text", content.text)
            .put("time", time)
        prefs.edit().putString(
            SEEN,
            JSONArray(
                kept.map {
                    JSONObject().put("hash", it.hash).put("key", it.key).put("when", it.whenMs).put("at", it.at)
                },
            ).toString(),
        ).apply()
        saveItems(NotificationRules.bound(rawItems() + item, now) { it.getLong("time") })
    }

    fun items(now: Long): List<Map<String, Any>> {
        val all = rawItems()
        val live = NotificationRules.bound(all, now) { it.getLong("time") }
        if (live.size != all.size) saveItems(live)
        val apps = appsJson()
        return live.map {
            val pkg = it.getString("package")
            mapOf(
                "id" to it.getString("id"),
                "package" to pkg,
                "label" to apps.optString(pkg, pkg),
                "title" to it.getString("title"),
                "text" to it.getString("text"),
                "time" to it.getLong("time"),
            )
        }
    }

    fun remove(id: String) = saveItems(rawItems().filter { it.getString("id") != id })

    private companion object {
        const val ENABLED = "enabled"
        const val ALLOWED = "allowed"
        const val APPS = "apps"
        const val ITEMS = "items"
        const val SEEN = "seen"
        const val MAX_APPS = 150
    }
}
