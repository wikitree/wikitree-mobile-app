package org.wikitree.treeapps

import android.webkit.CookieManager
import org.json.JSONArray
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL

/**
 * Calls to the WikiTree API as the logged-in member, with the web view's cookies. They go to the
 * site's own address, where those cookies count: without them WikiTree holds back the details of
 * private profiles the member may see. Logged out, or if that call fails, the public API is asked.
 */
object WikiTreeApi {
    private const val SITE = "https://www.wikitree.com/api.php"
    private const val PUBLIC = "https://api.wikitree.com/api.php"

    /** What the API said, and whether it was asked with the member's login. */
    class Answer(val json: JSONObject, val asMember: Boolean)

    /** The login cookies, if any, to pass to [call]. */
    fun cookie(): String? = try {
        CookieManager.getInstance().getCookie(SITE)?.takeIf { it.isNotBlank() }
    } catch (_: Exception) {
        null
    }

    /**
     * Ask the API, off the main thread; null if no answer came. [params] is the query without the
     * app's ID, and [accept] says whether an answer is what was asked for (not an error, say).
     */
    fun call(params: String, cookie: String?, accept: (JSONObject) -> Boolean = { true }): Answer? {
        if (cookie != null) get(SITE, params, cookie)?.takeIf(accept)?.let { return Answer(it, true) }
        return get(PUBLIC, params, null)?.takeIf(accept)?.let { Answer(it, false) }
    }

    private fun get(api: String, params: String, cookie: String?): JSONObject? = try {
        val conn = URL("$api?appId=TreeAppsMobile&$params").openConnection() as HttpURLConnection
        conn.connectTimeout = 10_000
        conn.readTimeout = 15_000
        if (cookie != null) conn.setRequestProperty("Cookie", cookie)
        try {
            if (conn.responseCode != 200) null
            else JSONArray(conn.inputStream.bufferedReader().use { it.readText() }).optJSONObject(0)
        } finally {
            conn.disconnect()
        }
    } catch (_: Exception) {
        null
    }
}
