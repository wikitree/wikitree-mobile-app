package org.wikitree.treeapps

import android.app.Activity
import android.content.Context
import android.net.Uri
import android.webkit.WebView
import org.json.JSONObject

/**
 * "Ask Genie" on the start screen. Genie is the WikiTree Browser Extension's assistant (see [Wbe]):
 * it searches WikiTree, answers questions and, with an AI key in WBE's settings, more. It lives on
 * wikitree.com pages, so asking opens a page sheet on a profile, and shared/genie.js opens Genie
 * there with the question already sent. People the question names who are on the start screen are
 * put in as their WikiTree IDs (see [GenieNames]), and the profile is the first of them; with
 * nobody named it is the person the start screen's Tree Apps are for (Genie then knows who "him"
 * or "her" is), or WikiTree's home page with nobody at all.
 *
 * Genie fills the sheet (genie.js pins its window to the page's edges), so the profile underneath
 * isn't seen; closing Genie closes the sheet too.
 */
object Genie {
    /** Genie needs WBE, which the member can turn off. */
    fun isAvailable(activity: Activity) = Wbe.isEnabled(activity)

    /**
     * Things to type that work without an AI key: Genie's own hint examples (PLACEHOLDER_EXAMPLES
     * in WBE's chat.js, each tested there to work without AI). In English, as Genie reads English.
     */
    val EXAMPLES = listOf(
        "my fan chart", "Darwin-15's descendants", "Robinsons born in Devon 1850-1899",
        "my connection to Darwin-15", "the Beacalls of Shropshire",
    )

    /** Questions an AI key lets Genie take: from AI_PLACEHOLDER_EXAMPLES in chat.js and Genie's AI help. */
    val AI_EXAMPLES = listOf(
        "How am I related to Charles Darwin?", "Who were my great-grandparents?",
        "Beacalls who emigrated to Australia", "What was life like in Cornwall in the 1840s?",
    )

    /** The page genie.js goes to when Genie is closed; the sheet closes then. */
    const val CLOSED_URL = "wikitree-app:genie-closed"

    /** WBE's AI providers' key settings, as in its shared_ai_options.js. */
    private val AI_KEYS = mapOf(
        "openai" to "openAIKey", "gemini" to "geminiKey", "claude" to "claudeKey",
        "perplexity" to "perplexityKey", "xai" to "xaiKey", "ollama" to "ollamaKey",
    )

    /**
     * Whether Genie has an AI key, so it can take questions in the member's own words; without
     * one it understands short searches. Read the way WBE reads it (aiConfigFor in WBE): the key
     * of the chosen provider, or the only key there is. On a phone Ollama is always Ollama Cloud,
     * which needs a key too.
     */
    fun hasAiKey(context: Context): Boolean {
        val options = Wbe.syncSetting(context, "sharedAI_options") as? JSONObject
        // (settings saved before WBE shared them between its features, and not moved yet)
        val legacy = listOf("chat_options", "autoBio_options").mapNotNull { Wbe.syncSetting(context, it) as? JSONObject }
        fun value(id: String): String {
            val shared = options?.opt(id)
            if (shared != null && shared != JSONObject.NULL) return shared.toString().trim()
            return legacy.firstNotNullOfOrNull { it.optString(id).trim().ifEmpty { null } } ?: ""
        }
        val chosen = value("aiProvider").ifEmpty { "openai" }
        if (value(AI_KEYS[chosen] ?: "openAIKey").isNotEmpty()) return true
        return AI_KEYS.values.count { value(it).isNotEmpty() } == 1
    }

    /**
     * Open Genie over the app on [personId]'s profile, asking [question] ("" just opens it). With
     * [help] "examples", Genie opens on its own list of what it understands ("What can I type?");
     * with "ai", on its own help on getting an AI key and adding it.
     */
    fun open(activity: Activity, question: String, personId: String, help: String? = null) {
        val page = if (personId.isBlank()) "https://www.wikitree.com/"
        else "https://www.wikitree.com/wiki/" + Uri.encode(personId)
        WikiTreeSheet(activity).show(Uri.parse(page), genie = question.trim(), genieHelp = help)
    }

    /**
     * Called by the sheet when a page has loaded. [opened] runs once Genie has opened on this page
     * (genie.js leaves a note of how it went in window.__wtGenieNote, looked at every second), and
     * [failed] if it couldn't open or the page didn't say in time.
     */
    fun ask(activity: Activity, web: WebView, question: String, help: String?, opened: () -> Unit, failed: () -> Unit) {
        val js = activity.assets.open("genie.js").bufferedReader().use { it.readText() }
        val options = JSONObject().put("help", help ?: false)
        web.evaluateJavascript(js + "\n;window.__wtAskGenie(" + JSONObject.quote(question) + ", " + options + "); void 0;", null)
        val page = web.url
        var tries = 0
        fun check() {
            if (web.url != page) return
            if (++tries > 45) return failed()
            web.evaluateJavascript("window.__wtGenieNote || ''") { raw ->
                val note = raw?.trim('"').orEmpty()
                when {
                    note.isEmpty() -> web.postDelayed({ check() }, 1000)
                    !note.startsWith("failed") -> opened()
                    else -> {
                        android.util.Log.w("Genie", note)
                        failed()
                    }
                }
            }
        }
        web.postDelayed({ check() }, 1000)
    }
}
