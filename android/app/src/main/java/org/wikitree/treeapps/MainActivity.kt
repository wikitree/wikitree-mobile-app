package org.wikitree.treeapps

import android.annotation.SuppressLint
import android.app.Activity
import android.app.AlertDialog
import android.content.ActivityNotFoundException
import android.content.Intent
import android.content.ClipData
import android.content.Context
import android.content.pm.ActivityInfo
import android.content.res.Configuration
import android.content.pm.ShortcutInfo
import android.content.pm.ShortcutManager
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.drawable.Icon
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.print.PrintAttributes
import android.print.PrintManager
import android.text.InputType
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.view.WindowInsets
import android.webkit.CookieManager
import android.webkit.RenderProcessGoneDetail
import android.webkit.ValueCallback
import android.webkit.WebChromeClient
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.Button
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.PopupMenu
import android.widget.ProgressBar
import android.widget.TextView
import android.widget.Toast
import androidx.browser.customtabs.CustomTabColorSchemeParams
import androidx.browser.customtabs.CustomTabsIntent
import androidx.core.content.FileProvider
import androidx.core.content.pm.PackageInfoCompat
import androidx.webkit.WebViewCompat
import androidx.webkit.WebViewFeature
import org.json.JSONObject
import java.io.File

/**
 * A thin shell around the WikiTree Tree Apps (https://www.wikitree.com/apps/).
 *
 * It loads the real Tree Apps page in a WebView, hides the site's header, Tree App/ID bar
 * and footer (see assets/shell.js), and puts a slim native bar on top with:
 *   - the current Tree App (tap to pick another),
 *   - the current WikiTree ID (tap for saved and recent people, or to type another ID),
 *   - a menu for Apps login/logout, reload, and opening things in the browser.
 *
 * Each Tree App keeps its own settings and controls, exactly as on the website.
 */
class MainActivity : Activity() {

    private lateinit var web: WebView
    private lateinit var btnApp: Button
    private lateinit var btnPerson: Button
    private lateinit var btnControls: Button
    private lateinit var progress: ProgressBar
    /** The "No connection" screen, over the WebView's own error page. */
    private lateinit var offline: View
    /** True from a page load's error until a load succeeds; the address that failed, for Retry. */
    private var loadFailed = false
    private var failedUrl: String? = null

    private val prefs by lazy { getSharedPreferences("shell", MODE_PRIVATE) }
    /** Saved and recent people, kept on the phone. */
    private val people by lazy { PeopleStore(this) }
    /** The member's watchlist, for birthdays and name suggestions. */
    private val watchlist by lazy { WatchlistStore(this) }
    private var notifyAnswer: ((Boolean) -> Unit)? = null
    private val shellJs by lazy { shellTextJs() + assets.open("shell.js").bufferedReader().use { it.readText() } }

    /** shell.js's own few words (shell_* strings), in the phone's language, as window.__wtShellText. */
    private fun shellTextJs(): String {
        val text = JSONObject()
        mapOf(
            "shell_about_numbers" to R.string.shell_about_numbers,
            "shell_about_xtree" to R.string.shell_about_xtree,
            "shell_biocheck_on" to R.string.shell_biocheck_on,
            "shell_biocheck_off" to R.string.shell_biocheck_off,
            "shell_age_now" to R.string.shell_age_now,
            "shell_age_minutes" to R.string.shell_age_minutes,
            "shell_age_hours" to R.string.shell_age_hours,
            "shell_saved_note" to R.string.shell_saved_note,
            "shell_saved_chip" to R.string.shell_saved_chip,
            "shell_updating" to R.string.shell_updating,
        ).forEach { (key, id) -> text.put(key, getString(id)) }
        return "window.__wtShellText = $text;\n"
    }

    /** shared/views.json: the Tree App list used until the page has loaded its own. */
    private val viewsJson by lazy { JSONObject(assets.open("views.json").bufferedReader().use { it.readText() }) }
    private val knownViews by lazy {
        val arr = viewsJson.getJSONArray("views")
        (0 until arr.length()).map { arr.getJSONObject(it).let { o -> o.getString("key") to o.getString("title") } }
    }
    /** Wide charts: on phones the shell turns to landscape and locks there while they are open. */
    private val landscapeViews by lazy {
        val arr = viewsJson.getJSONArray("views")
        (0 until arr.length()).map { arr.getJSONObject(it) }
            .filter { it.optBoolean("landscape") }.map { it.getString("key") }.toSet()
    }
    private val defaultView by lazy { viewsJson.optString("defaultView", "fanchart") }

    private var currentId = ""
    private var currentView = ""
    private var loggedIn = false
    private var pageViews: List<Pair<String, String>> = emptyList()
    private var showBars = false

    /** Whether the current Tree App's own controls are showing. They start hidden, per app. */
    private var showControls = false
    /** Whether the current Tree App has controls the shell knows how to hide. */
    private var hasControls = false
    /** The launch link already opened, so a recreation from saved state does not open it again. */
    /** The #name=...&view=... of a link still to be confirmed once the page has finished loading. */
    private var pendingHash: String? = null
    private var controlsFor = ""
    /**
     * False until a Tree App is asked for: the start screen is up, or will be. It must be false
     * while onCreate restores the last Tree App, or a wide one turns the phone to landscape for a
     * moment before the start screen turns it back.
     */
    private var started = false

    /** Set while heading back to the tree from a site page, so a failed return can't loop. */
    private var returning = false

    private var fileCallback: ValueCallback<Array<Uri>>? = null

    @SuppressLint("SetJavaScriptEnabled")
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // "Share this chart" draws the whole chart, including the parts off screen (ChartCapture).
        // Only allowed before the first web view is made.
        try { WebView.enableSlowWholeDocumentDraw() } catch (_: Exception) {}
        setContentView(R.layout.activity_main)
        // Read the stored watchlist off the main thread, so the start screen does not wait for it.
        Thread { watchlist.all() }.start()

        web = findViewById(R.id.web)
        btnApp = findViewById(R.id.btn_app)
        btnPerson = findViewById(R.id.btn_person)
        btnControls = findViewById(R.id.btn_controls)
        progress = findViewById(R.id.progress)
        offline = findViewById(R.id.error)
        findViewById<Button>(R.id.btn_retry).setOnClickListener { retryLoad() }

        applySystemBarInsets(findViewById(R.id.root))

        currentId = prefs.getString(KEY_ID, "") ?: ""
        currentView = prefs.getString(KEY_VIEW, "") ?: ""
        updateBar()

        btnApp.setOnClickListener { pickApp() }
        btnPerson.setOnClickListener { showPeople() }
        btnControls.setOnClickListener { if (hasControls) setControls(!showControls) }
        findViewById<Button>(R.id.btn_menu).setOnClickListener { showMenu(it) }
        findViewById<View>(R.id.btn_share).setOnClickListener { shareChart() }
        findViewById<View>(R.id.btn_print).setOnClickListener { printChart() }
        findViewById<View>(R.id.btn_browser).setOnClickListener { openInBrowser() }
        findViewById<View>(R.id.btn_saved).setOnClickListener { showPeople() }
        updateTabletBar(resources.configuration)

        setUpWebView()

        // When Android recreates the app (after closing it in the background, or after an
        // update) it hands back the intent the app was opened with. A link or shortcut that was
        // already acted on must not undo where the user has been since, so each one carries a
        // stamp from LinkActivity and the last stamp acted on is remembered.
        val stamp = intent?.getLongExtra(LinkActivity.EXTRA_STAMP, 0L) ?: 0L
        val isNew = stamp != 0L && stamp != prefs.getLong(KEY_HANDLED_STAMP, 0L)
        val link = intent?.data?.takeIf { isNew && isShellLink(it) }
        val people = isNew && intent?.action == ACTION_PEOPLE
        if (isNew) prefs.edit().putLong(KEY_HANDLED_STAMP, stamp).apply()
        // After an update Android can start the app twice in a row for one link: once with the
        // link, then again with the intent the old task was opened with. The second start must
        // not put the start screen over the link, so it just loads what the link chose.
        val afterLink = android.os.SystemClock.elapsedRealtime() - lastLinkAt < 10_000
        // (a profile link's page is opened again for as long as it has not been closed)
        val profile = if (link != null) link.takeIf { profileId(it) != null } else lastProfile.takeIf { !people }
        lastProfile = profile
        if (profile != null) {
            // A profile link: that page, over the start screen.
            web.post {
                showStart()
                showProfileLink(profile)
            }
        } else if (link != null) {
            lastLinkAt = android.os.SystemClock.elapsedRealtime()
            started = true
            openLink(link)
        } else if (people || afterLink) {
            // The "Change person" shortcut: load, then offer the People screen. (The very first
            // run gets the start screen too: loading the Tree Apps page with nobody chosen shows
            // WikiTree's own login page to someone who is not logged in.)
            started = true
            loadStart()
            // (not before the People screen, which calls it once it is up: the same flip otherwise)
            if (!people) applyOrientation()
            if (people) web.post { if (!isFinishing && !isDestroyed) showPeople() }
        } else {
            // A fresh launch, or Android bringing the app back after closing it (as it does
            // after an update): offer where to go instead of reloading the last Tree App.
            // (turned already, so nothing shows upright before the start screen is up)
            applyOrientation()
            web.post { showStart() }
        }
        updateShortcuts()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val stamp = intent.getLongExtra(LinkActivity.EXTRA_STAMP, 0L)
        if (stamp != 0L) prefs.edit().putLong(KEY_HANDLED_STAMP, stamp).apply()
        if (intent.action == ACTION_PEOPLE) {
            if (!started) {
                leaveStart()
                loadStart()
            }
            showPeople()
        }
        intent.data?.takeIf { isShellLink(it) }?.let {
            if (profileId(it) != null) {
                // (after the start screen, if onCreate has only just asked for that: not under it)
                web.post { showProfileLink(it) }
            } else {
                // (nothing may cover the chart that was asked for)
                WikiTreeSheet.closeAll(this)
                peopleDialog?.dismiss()
                leaveStart()
                openLink(it)
            }
        }
    }

    /** Load the last person and app (or the Tree Apps front page when there is none yet). */
    private fun loadStart() {
        val start = startUrl()
        pendingHash = Uri.parse(start).encodedFragment
        web.loadUrl(start)
    }

    private var startDialog: PeopleDialog? = null

    /** The start screen: pick a saved or recent person, or pick a Tree App. */
    private fun showStart() {
        if (started || isFinishing || isDestroyed) return
        // Reached from the menu ("Home") or with Back, the Tree App stays loaded underneath:
        // picking the same person and app shows it as it was. After "Home", Back returns to it;
        // after Back, another Back leaves the app.
        val loaded = isTreeAppsUrl(Uri.parse(web.url ?: ""))
        if (loaded) collectPeople()
        val returnToApp = {
            leaveStart(keepTrail = true)
            if (stale) loadAfresh(startUrl())
        }
        startDialog = PeopleDialog(
            activity = this,
            store = people,
            currentId = currentId,
            currentView = currentView,
            appTitle = { viewTitle(it) },
            onPick = { leaveStart(); show(it.id, it.view.ifBlank { currentView }) },
            start = PeopleDialog.Start(
                apps = views(),
                onApp = { leaveStart(); show(currentId.ifBlank { people.me()?.id ?: "" }, it) },
                onReturn = returnToApp,
                onBack = { if (loaded && !startByBack) returnToApp() else finish() },
                backTo = if (loaded) viewTitle(currentView) else null,
                onLogOut = { logOut() },
                askToNotify = { askToNotify(it) },
                landscape = { prefs.getBoolean(KEY_HOME_LANDSCAPE, false) },
                onLandscape = { toggleHomeLandscape() },
            ),
            watchlist = watchlist,
            apps = views(),
        ).also {
            it.show()
            applyOrientation()
            // Once a week the watchlist is fetched again, quietly, if it has been loaded before.
            if (watchlist.fetchedAt != 0L && watchlist.isStale) it.loadWatchlist(watchlist, quiet = true)
        }
    }

    override fun onDestroy() {
        // A page left open would stay counted as showing after this activity is gone.
        WikiTreeSheet.closeAll(this)
        super.onDestroy()
    }

    override fun onPause() {
        super.onPause()
        collectPeople()
        // Cookies (the WikiTree login among them) reach the disk only now and then by themselves.
        CookieManager.getInstance().flush()
    }

    /** Android 13 and later ask the user before an app may post notifications. */
    private fun askToNotify(answer: (Boolean) -> Unit) {
        val permission = "android.permission.POST_NOTIFICATIONS"
        if (android.os.Build.VERSION.SDK_INT < 33 || checkSelfPermission(permission) == android.content.pm.PackageManager.PERMISSION_GRANTED) {
            answer(true)
            return
        }
        notifyAnswer = answer
        requestPermissions(arrayOf(permission), REQ_NOTIFY)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != REQ_NOTIFY) return
        notifyAnswer?.invoke(grantResults.firstOrNull() == android.content.pm.PackageManager.PERMISSION_GRANTED)
        notifyAnswer = null
    }

    /** Whether the start screen was reached with the phone's Back, so Back again leaves the app. */
    private var startByBack = false

    /** "Home" in the menu, or Back: the start screen, leaving the Tree App as it is underneath. */
    private fun showHome(byBack: Boolean = false) {
        startByBack = byBack
        started = false
        // (turns the phone once it is up; turning before that would flash upright on the way)
        showStart()
    }

    /** "Home screen in landscape" in either ⋮ menu. */
    private fun toggleHomeLandscape() {
        prefs.edit().putBoolean(KEY_HOME_LANDSCAPE, !prefs.getBoolean(KEY_HOME_LANDSCAPE, false)).apply()
        applyOrientation()
    }

    /** Something was chosen (or a link arrived): the start screen is done with. */
    private fun leaveStart(keepTrail: Boolean = false) {
        if (!started && !keepTrail) trail.clear()
        started = true
        startDialog?.dismiss()
        startDialog = null
        applyOrientation()
    }

    /**
     * A profile link (/wiki/Windsor-1) from another app: show the page itself, over whatever is on
     * screen (a chart, the start screen, the People screen). Closing it goes back to that.
     */
    private fun showProfileLink(uri: Uri) {
        lastProfile = uri
        WikiTreeSheet(this).show(uri) {
            // (not when Android is replacing this activity: the next one opens the page again)
            if (lastProfile == uri && !isFinishing && !isDestroyed) lastProfile = null
        }
    }

    /**
     * Open a Tree Apps link. Its person and app are remembered first, because the site may send
     * the page to the login page and the return trip to the tree then uses them. If the Tree Apps
     * page is already open, a link that only differs in its #hash switches in place.
     */
    private fun openLink(uri: Uri) {
        readHash(uri)
        if (uri.fragment != null) addToTrail(currentId, currentView)
        pendingHash = uri.encodedFragment
        val current = Uri.parse(web.url ?: "")
        // The Tree Apps page switches person and app on a hash change, whatever its path shows.
        if (isTreeAppsUrl(current) && uri.fragment != null) {
            web.evaluateJavascript("location.hash = ${JSONObject.quote("#" + uri.encodedFragment)}", null)
        } else if (uri.fragment != null && currentId.isNotBlank()) {
            // Load it the way the shell's own start page is loaded (/apps/<ID>#name=...&view=...).
            // A bare /apps/#... link loaded fresh showed the site's default app and person instead.
            web.loadUrl(startUrl())
        } else {
            web.loadUrl(uri.toString())
        }
    }

    override fun onSaveInstanceState(outState: Bundle) {
        super.onSaveInstanceState(outState)
        // The web view's history is not saved here: nothing reads it back (the app starts on the
        // start screen), and after a long session it is too big for Android, which then ends the
        // app as it goes into the background (TransactionTooLargeException).
        outState.putBoolean(KEY_STARTED, started)
    }

    /** Where a touch that started on the green bar went down, or null. */
    private var barDownX = 0f
    private var barDownY: Float? = null

    /**
     * Swipe down on the green bar to show the app's controls, up to hide them (as on iOS).
     * Once a touch on the bar turns into a vertical swipe, the bar buttons get a cancel, so a
     * swipe that starts on the Person or app button doesn't also press it.
     */
    override fun dispatchTouchEvent(ev: MotionEvent): Boolean {
        val bar = findViewById<View>(R.id.bar)
        when (ev.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                val at = IntArray(2).also { bar.getLocationOnScreen(it) }
                barDownY = if (ev.rawY >= at[1] && ev.rawY < at[1] + bar.height) ev.rawY else null
                barDownX = ev.rawX
            }
            MotionEvent.ACTION_MOVE, MotionEvent.ACTION_UP -> barDownY?.let { startY ->
                val dy = ev.rawY - startY
                val dx = ev.rawX - barDownX
                val swipe = kotlin.math.abs(dy) > 12 * resources.displayMetrics.density &&
                    kotlin.math.abs(dy) > kotlin.math.abs(dx)
                if (swipe) {
                    barDownY = null
                    val cancel = MotionEvent.obtain(ev).apply { action = MotionEvent.ACTION_CANCEL }
                    super.dispatchTouchEvent(cancel)
                    cancel.recycle()
                    if (hasControls) setControls(dy > 0)
                    return true
                }
                if (ev.actionMasked == MotionEvent.ACTION_UP) barDownY = null
            }
            MotionEvent.ACTION_CANCEL -> barDownY = null
        }
        return super.dispatchTouchEvent(ev)
    }

    /**
     * The charts (person and Tree App) shown since the start screen, the current one last, for
     * Back. Not the web view's own history: that also holds login pages and the site's default
     * chart, and charts from before the last visit to the start screen.
     */
    private val trail = mutableListOf<Pair<String, String>>()
    /** When the shell last asked for a chart itself, by the phone's uptime clock. */
    private var askedAt = 0L

    private fun addToTrail(id: String, view: String) {
        askedAt = android.os.SystemClock.elapsedRealtime()
        appendToTrail(id, view)
    }

    private fun appendToTrail(id: String, view: String) {
        if (id.isBlank() || view.isBlank()) return
        val last = trail.lastOrNull()
        if (last == null || !last.first.equals(id, ignoreCase = true) || last.second != view) trail.add(id to view)
    }

    /** Back: the chart before this one, then the start screen, and from there out of the app. */
    @Deprecated("Deprecated in Java")
    override fun onBackPressed() {
        val onChart = !loadFailed && !stale && isTreeAppsUrl(Uri.parse(web.url ?: ""))
        if (onChart && trail.size > 1) {
            trail.removeAt(trail.lastIndex)
            trail.last().let { show(it.first, it.second) }
        } else {
            showHome(byBack = true)
        }
    }

    // ---- WebView ---------------------------------------------------------------------------

    @SuppressLint("SetJavaScriptEnabled")
    private fun setUpWebView() {
        with(web.settings) {
            javaScriptEnabled = true
            domStorageEnabled = true
            loadWithOverviewMode = false
            useWideViewPort = true
            builtInZoomControls = true
            displayZoomControls = false
            setSupportZoom(true)
            mediaPlaybackRequiresUserGesture = true
        }
        // Tan (dark in the phone's dark theme) until the page draws, not a white flash.
        web.setBackgroundColor(getColor(R.color.wt_tan))
        CookieManager.getInstance().setAcceptCookie(true)
        CookieManager.getInstance().setAcceptThirdPartyCookies(web, true)

        // Inject the hiding CSS before the page draws, so the site bars never flash on screen.
        // Older WebViews fall back to injecting when the page finishes loading.
        if (WebViewFeature.isFeatureSupported(WebViewFeature.DOCUMENT_START_SCRIPT)) {
            WebViewCompat.addDocumentStartJavaScript(web, shellJs, setOf(SITE_ORIGIN))
        }
        forgetScript = null
        tellPageForget()
        tellPageNight()

        web.webViewClient = object : WebViewClient() {
            override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
                val uri = request.url
                if (uri.scheme != "http" && uri.scheme != "https") {
                    openExternally(uri) // mailto:, tel:, etc.
                    return true
                }
                val host = uri.host ?: return false
                val onWikiTree = host == "wikitree.com" || host.endsWith(".wikitree.com")
                // Tree Apps pages always stay in the app.
                if (isTreeAppsUrl(uri)) return false
                // Redirects stay too: the Apps login goes to api.wikitree.com and back, and may
                // pass through the WikiTree site login page on the way.
                if (onWikiTree && request.isRedirect) return false
                // So does anything followed from a page that isn't a Tree App (i.e. mid-login).
                val from = Uri.parse(view.url ?: "")
                if (onWikiTree && !isTreeAppsUrl(from)) return false
                // Everything else (profile links, sources, help pages) opens in a browser sheet
                // over the tree, so closing it returns to the tree exactly as it was.
                openInSheet(uri)
                return true
            }

            override fun onPageStarted(view: WebView, url: String, favicon: Bitmap?) {
                progress.visibility = View.VISIBLE
                // The "No connection" screen stays up until a load succeeds, so a Retry that
                // fails again doesn't flash the WebView's error page.
                loadFailed = false
            }

            override fun onPageFinished(view: WebView, url: String) {
                progress.visibility = View.GONE
                // This is the WebView's error page finishing: leave it hidden behind the
                // "No connection" screen and run none of the shell's page work on it.
                if (loadFailed) return
                setOffline(false)
                view.evaluateJavascript(nightJs(), null)
                val uri = Uri.parse(url)
                if (shouldReturnToTree(uri)) {
                    // After logging in, the site lands on its own pages (e.g. the Navigation Home
                    // Page). Go back to the tree; the Tree Apps page then completes the Apps login.
                    if (!returning) {
                        returning = true
                        view.loadUrl(startUrl())
                        return
                    }
                } else if (isTreeAppsUrl(uri)) {
                    returning = false
                    // A link that arrived while the page was still starting up (the Apps login
                    // can reload it) may have been overwritten by the site's default person and
                    // app, so apply it again now; setting the same hash again does nothing.
                    val pending = pendingHash
                    if (pending != null) {
                        pendingHash = null
                        view.evaluateJavascript("location.hash = ${JSONObject.quote("#$pending")}", null)
                    } else {
                        appendToTrail(currentId, currentView)
                    }
                }
                if (uri.host == SITE_HOST) {
                    view.evaluateJavascript(forgetJs() + shellJs, null)
                    view.evaluateJavascript("window.__wtShellSetBars && __wtShellSetBars($showBars)", null)
                    applyControls()
                }
                refreshState()
                refreshSoon()
            }

            override fun doUpdateVisitedHistory(view: WebView, url: String, isReload: Boolean) {
                // Fires for hash changes too, which is how the Tree Apps switch person/app.
                val uri = Uri.parse(url)
                readHash(uri)
                // A person or app chosen on the page itself. Not while a page loads (the site may
                // start with its own default chart) or just after the shell asked for a chart (the
                // change may be an earlier one arriving late, as when Back is pressed quickly).
                val settled = progress.visibility != View.VISIBLE &&
                    android.os.SystemClock.elapsedRealtime() - askedAt > 1500
                if (settled && isTreeAppsUrl(uri) && uri.fragment != null) appendToTrail(currentId, currentView)
            }

            override fun onRenderProcessGone(view: WebView, detail: RenderProcessGoneDetail): Boolean {
                // Android stopped the page engine (short of memory with a big chart, or it failed).
                // Unhandled, Android would end the whole app; a new web view loads the chart again.
                android.util.Log.w("TreeApps", "page engine gone (crashed: ${detail.didCrash()}); loading again")
                replaceWebView(view)
                return true
            }

            override fun onReceivedError(view: WebView, request: WebResourceRequest, error: WebResourceError) {
                if (request.isForMainFrame) {
                    progress.visibility = View.GONE
                    loadFailed = true
                    failedUrl = request.url.toString()
                    setOffline(true)
                }
            }
        }

        web.webChromeClient = object : WebChromeClient() {
            // Some apps (CC7, One Name Trees) can load a saved file.
            override fun onShowFileChooser(
                webView: WebView,
                callback: ValueCallback<Array<Uri>>,
                params: FileChooserParams,
            ): Boolean = chooseFiles(callback, params)
        }
    }

    /**
     * The page engine behind [gone] has stopped, so it can never draw or load again: put a fresh
     * web view in its place, set up like the first, and load the chart again.
     */
    private fun replaceWebView(gone: WebView) {
        if (gone !== web) {
            (gone.parent as? ViewGroup)?.removeView(gone)
            gone.destroy()
            return
        }
        // A Share or Print in progress would wait for the old web view for ever.
        capture?.cancel()
        capture = null
        val parent = gone.parent as? ViewGroup
        val index = parent?.indexOfChild(gone) ?: -1
        val reload = gone.url?.startsWith("http") == true
        parent?.removeView(gone)
        gone.destroy()
        web = WebView(this).apply { id = R.id.web }
        parent?.addView(web, index, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))
        hasControls = false
        updateBar()
        setUpWebView()
        if (reload) loadStart()
    }

    private fun setOffline(show: Boolean) {
        offline.visibility = if (show) View.VISIBLE else View.GONE
        // Keep the WebView's own error page from being read out behind the panel.
        web.importantForAccessibility =
            if (show) View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS else View.IMPORTANT_FOR_ACCESSIBILITY_AUTO
    }

    /** Retry on the "No connection" screen: load again the page that failed, where the user was. */
    private fun retryLoad() {
        val url = failedUrl?.takeIf { it.startsWith("http") }
            ?: web.url?.takeIf { it.startsWith("http") }
            ?: startUrl()
        web.loadUrl(url)
    }

    /**
     * The phone's file picker for a page's file box: a saved file for some Tree Apps, or a photo to
     * upload to a profile in the page sheet (see [WikiTreeSheet]).
     */
    fun chooseFiles(callback: ValueCallback<Array<Uri>>, params: WebChromeClient.FileChooserParams): Boolean {
        fileCallback?.onReceiveValue(null)
        fileCallback = callback
        return try {
            startActivityForResult(params.createIntent(), REQ_FILE)
            true
        } catch (e: ActivityNotFoundException) {
            fileCallback = null
            false
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (VoiceSearch.onResult(requestCode, resultCode, data)) return
        if (requestCode == REQ_FILE) {
            fileCallback?.onReceiveValue(WebChromeClient.FileChooserParams.parseResult(resultCode, data))
            fileCallback = null
        } else {
            super.onActivityResult(requestCode, resultCode, data)
        }
    }

    // ---- State from the page -----------------------------------------------------------------

    private fun readHash(uri: Uri) {
        if (uri.host != SITE_HOST || uri.path?.startsWith("/apps") != true) return
        val frag = uri.fragment ?: return
        val params = frag.split("&").mapNotNull {
            val i = it.indexOf('=')
            if (i > 0) it.substring(0, i) to Uri.decode(it.substring(i + 1)) else null
        }.toMap()
        params["name"]?.takeIf { it.isNotBlank() }?.let { currentId = it }
        params["view"]?.takeIf { it.isNotBlank() }?.let { currentView = it }
        save()
        updateBar()
    }

    private fun refreshState() {
        web.evaluateJavascript("window.__wtShellState ? __wtShellState() : null") { raw ->
            if (raw == null || raw == "null") return@evaluateJavascript
            try {
                // evaluateJavascript returns the string JSON-encoded, so decode twice.
                val json = JSONObject(JSONObject("{\"v\":$raw}").getString("v"))
                json.optString("id").takeIf { it.isNotBlank() }?.let { currentId = it }
                json.optString("view").takeIf { it.isNotBlank() }?.let { currentView = it }
                loggedIn = json.optBoolean("loggedIn")
                if (loggedIn && progress.visibility != View.VISIBLE) stale = false
                val before = prefs.getLong(KEY_FORGET_SAVED, 0L)
                if (before > 0 && json.optLong("forgot") == before) {
                    prefs.edit().remove(KEY_FORGET_SAVED).apply()
                    tellPageForget()
                }
                val had = hasControls
                hasControls = json.optBoolean("hasControls")
                if (hasControls && !had && !showControls) hintControls()
                val arr = json.optJSONArray("views")
                if (arr != null && arr.length() > 0) {
                    pageViews = (0 until arr.length()).map {
                        val p = arr.getJSONArray(it)
                        p.getString(0) to p.getString(1)
                    }
                }
                save()
                updateBar()
            } catch (_: Exception) {
            }
        }
    }

    private fun save() {
        prefs.edit().putString(KEY_ID, currentId).putString(KEY_VIEW, currentView).apply()
        if (currentId.isNotBlank() && currentView.isNotBlank() && people.visit(currentId, currentView)) {
            updateShortcuts()
        }
    }

    private fun updateBar() {
        btnApp.text = viewTitle(currentView) ?: getString(R.string.choose_app)
        btnPerson.text = currentId.ifBlank { getString(R.string.change_person) }
        if (controlsFor != currentView) {
            // A different Tree App: use its own remembered choice (hidden unless shown before).
            controlsFor = currentView
            showControls = prefs.getBoolean("controls_$currentView", false)
            hasControls = false
            applyControls()
            refreshSoon()
        }
        btnControls.alpha = if (hasControls) 1f else 0.35f
        btnControls.setTextColor(getColor(if (showControls) R.color.wt_gold else R.color.on_green))
        applyOrientation()
    }

    private fun setControls(show: Boolean) {
        showControls = show
        prefs.edit().putBoolean("controls_$currentView", show).apply()
        applyControls()
        updateBar()
    }

    private fun applyControls() {
        web.evaluateJavascript("window.__wtShellSetControls && __wtShellSetControls($showControls)", null)
    }

    /** The apps build their controls a moment after the page or app changes, so look again then.
     *  Some take much longer (Ahnentafel for a big tree builds for 20 to 30 seconds), so until the
     *  controls are found, keep looking every 3 seconds for three minutes. */
    private fun refreshSoon() {
        val gen = ++refreshGen
        web.postDelayed({ refreshState() }, 1500)
        web.postDelayed({ refreshState() }, 4000)
        pollControls(gen, 7000)
    }

    private var refreshGen = 0

    private fun pollControls(gen: Int, at: Long) {
        if (at > 180_000) return
        web.postDelayed({
            if (gen != refreshGen || hasControls) return@postDelayed
            refreshState()
            pollControls(gen, at + 3000)
        }, 3000)
    }

    /** Explain the hidden controls the first few times they are hidden. */
    private fun hintControls() {
        val shown = prefs.getInt("controlsHintCount", 0)
        if (shown >= 3) return
        prefs.edit().putInt("controlsHintCount", shown + 1).apply()
        Toast.makeText(this, R.string.controls_hint, Toast.LENGTH_LONG).show()
    }

    /** Called again by [WikiTreeSheet] as a page opens or closes over the app. */
    fun applyOrientation() {
        val isPhone = resources.configuration.smallestScreenWidthDp < 600
        // The start screen is not a wide chart, whatever the last app was, so it only locks if the
        // user asked for that (to save the screen turning between wide charts). A profile, another
        // page or the People screen open over either lets the lock go until it closes.
        val wide = if (started) prefs.getBoolean(KEY_AUTO_ROTATE, true) && currentView in landscapeViews
        else prefs.getBoolean(KEY_HOME_LANDSCAPE, false)
        val lock = wide && isPhone && !WikiTreeSheet.isShowing && peopleDialog?.isShowing != true
        val wanted = if (lock) ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
        else ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED
        if (requestedOrientation != wanted) requestedOrientation = wanted
    }

    private fun views(): List<Pair<String, String>> = pageViews.ifEmpty { knownViews }

    private fun viewTitle(key: String): String? = views().firstOrNull { it.first == key }?.second

    // ---- Bar actions -----------------------------------------------------------------------

    private fun pickApp() {
        val list = views()
        val titles = list.map { it.second }.toTypedArray()
        val checked = list.indexOfFirst { it.first == currentView }
        AlertDialog.Builder(this)
            .setTitle(R.string.choose_app)
            .setSingleChoiceItems(titles, checked) { d, which ->
                d.dismiss()
                show(currentId, list[which].first)
            }
            .setNegativeButton(R.string.cancel, null)
            .show()
    }

    private fun askPerson() {
        val input = EditText(this).apply {
            hint = getString(R.string.person_prompt)
            inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS
            setSingleLine()
            setText(currentId)
            selectAll()
        }
        val pad = (20 * resources.displayMetrics.density).toInt()
        val box = FrameLayout(this).apply {
            setPadding(pad, pad / 2, pad, 0)
            addView(input)
        }
        val dialog = AlertDialog.Builder(this)
            .setTitle(R.string.change_person)
            .setView(box)
            .setPositiveButton(R.string.go) { _, _ ->
                val id = input.text.toString().trim()
                if (id.isNotEmpty()) {
                    leaveStart()
                    show(id, currentView)
                }
            }
            .setNegativeButton(R.string.cancel, null)
            .create()
        dialog.window?.setSoftInputMode(android.view.WindowManager.LayoutParams.SOFT_INPUT_STATE_VISIBLE)
        dialog.show()
    }

    /** The People screen: saved and recent people, and a way to type a WikiTree ID. */
    private var peopleDialog: PeopleDialog? = null

    /**
     * Keep the people the Tree App on screen has loaded (ancestors, CC7 and so on), for the People
     * screen's name suggestions (see "People the Tree Apps load" in shell.js).
     */
    private fun collectPeople() {
        // (logging out has just cleared what was kept for the member who is leaving)
        if (people.loggingOut) return
        web.evaluateJavascript("window.__wtShellTakePeople ? __wtShellTakePeople() : null") { raw ->
            if (raw == null || raw == "null") return@evaluateJavascript
            // evaluateJavascript returns the string JSON-encoded, so decode twice.
            val json = try { JSONObject("{\"v\":$raw}").getString("v") } catch (_: Exception) { return@evaluateJavascript }
            watchlist.addSeen(json)
        }
    }

    private fun showPeople() {
        collectPeople()
        peopleDialog?.dismiss()
        peopleDialog = PeopleDialog(
            activity = this,
            store = people,
            currentId = currentId,
            currentView = currentView,
            appTitle = { viewTitle(it) },
            onPick = { show(it.id, it.view.ifBlank { currentView }) },
            watchlist = watchlist,
            apps = views(),
            onClosed = { applyOrientation() },
        ).also { it.show(); applyOrientation() }
    }

    // ---- Dark mode -------------------------------------------------------------------------

    private fun isNight(config: Configuration = resources.configuration) =
        config.uiMode and Configuration.UI_MODE_NIGHT_MASK == Configuration.UI_MODE_NIGHT_YES

    private var night = false
    private var nightScript: androidx.webkit.ScriptHandler? = null

    private fun nightJs() = "window.__wtShellSetDark ? window.__wtShellSetDark(${night}) : (window.__wtShellNight = ${night});"

    /**
     * Tell the Tree Apps page whether the phone is in dark mode, before each page draws. The web
     * view's own prefers-color-scheme stays as it was when the app started (the app handles
     * uiMode changes itself, so the web page and the chart on it are not reloaded), so shell.js
     * takes it from here instead.
     */
    private fun tellPageNight() {
        night = isNight()
        if (!WebViewFeature.isFeatureSupported(WebViewFeature.DOCUMENT_START_SCRIPT)) return
        nightScript?.remove()
        nightScript = WebViewCompat.addDocumentStartJavaScript(web, nightJs(), setOf(SITE_ORIGIN))
    }

    /**
     * The phone switched between light and dark while the app was open. The app handles uiMode
     * itself (see the manifest) so the chart is not reloaded; the colours are put right here.
     */
    /** Share, Print, Open in browser and Saved people get their own bar buttons when the window is tablet-sized
     *  (at least 600dp each way, so a split screen follows the window, not the device). */
    private fun updateTabletBar(config: Configuration) {
        val tablet = config.screenWidthDp >= 600 && config.screenHeightDp >= 600
        for (id in intArrayOf(R.id.btn_share, R.id.btn_print, R.id.btn_browser, R.id.btn_saved)) {
            findViewById<View>(id).visibility = if (tablet) View.VISIBLE else View.GONE
        }
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        updateTabletBar(newConfig)
        if (isNight(newConfig) == night) return
        tellPageNight()
        val tan = getColor(R.color.wt_tan)
        window.setBackgroundDrawable(android.graphics.drawable.ColorDrawable(tan))
        (web.parent as? View)?.setBackgroundColor(tan)
        web.setBackgroundColor(tan)
        web.evaluateJavascript(nightJs(), null)
        // The start and People screens are drawn again in the new colours, once any profile sheet
        // over them has closed, so the new screen does not cover the sheet.
        WikiTreeSheet.whenClosed("redraw") {
            if (startDialog != null) {
                startDialog?.dismiss()
                startDialog = null
                showStart()
            }
            if (peopleDialog?.isShowing == true) showPeople()
        }
    }

    /**
     * Long-press shortcuts on the app icon: saved people first, then recent ones, each opening in
     * the Tree App they were last shown in, plus one to type a new ID. They open as Tree Apps links.
     */
    private fun updateShortcuts() {
        val manager = getSystemService(ShortcutManager::class.java) ?: return
        val max = (manager.maxShortcutCountPerActivity - 1).coerceIn(0, 3)
        val picks = (people.saved() + people.recent()).distinctBy { it.id.lowercase() }.take(max)
        val list = picks.map { p ->
            val v = p.view.ifBlank { defaultView }
            val uri = Uri.parse("$APPS_URL${Uri.encode(p.id)}#name=${Uri.encode(p.id)}&view=${Uri.encode(v)}")
            val label = p.name.ifBlank { p.id }
            ShortcutInfo.Builder(this, "person_" + p.id.lowercase())
                .setShortLabel(label.take(24))
                .setLongLabel(listOfNotNull(label, viewTitle(v)).joinToString(" · ").take(48))
                .setIcon(Icon.createWithResource(this, R.drawable.ic_shortcut_person))
                .setIntent(Intent(Intent.ACTION_VIEW, uri, this, LinkActivity::class.java))
                .build()
        } + ShortcutInfo.Builder(this, "people")
            .setShortLabel(getString(R.string.shortcut_new))
            .setIcon(Icon.createWithResource(this, R.drawable.ic_shortcut_search))
            .setIntent(Intent(ACTION_PEOPLE, null, this, LinkActivity::class.java))
            .build()
        try {
            manager.dynamicShortcuts = list
        } catch (_: Exception) {
            // Rate-limited or not allowed on this launcher; the shortcuts are a convenience.
        }
    }

    /** A Share or Print that is getting the whole chart, if one is. */
    private var capture: ChartCapture? = null

    /** What is on screen as a picture, where the page is scrolled to, or null if that fails. */
    private fun captureChart(): Bitmap? = try {
        Bitmap.createBitmap(web.width, web.height, Bitmap.Config.ARGB_8888).also {
            val canvas = Canvas(it)
            canvas.translate(-web.scrollX.toFloat(), -web.scrollY.toFloat())
            web.draw(canvas)
        }
    } catch (_: Exception) {
        null
    }

    /** "Fan Chart: Beacall-6", for the share sheet and the printed page. */
    private fun chartTitle() = listOfNotNull(viewTitle(currentView), currentId.ifBlank { null }).joinToString(": ")

    /**
     * Print the whole chart, with its title and a link back to the same chart. The system print
     * dialog also has "Save as PDF", which saves to Files, Drive and so on.
     */
    private fun printChart() = captureWholeChart { bitmap ->
        val title = "WikiTree ${chartTitle()}"
        val manager = getSystemService(PRINT_SERVICE) as PrintManager
        val attributes = PrintAttributes.Builder()
            .setMediaSize(
                if (bitmap.width > bitmap.height) PrintAttributes.MediaSize.ISO_A4.asLandscape()
                else PrintAttributes.MediaSize.ISO_A4
            )
            .build()
        manager.print(title, ChartPrintAdapter(this, bitmap, title, startUrl()), attributes)
    }

    /**
     * The whole chart as a picture, without the app's controls (see ChartCapture), handed to
     * [then]; a message instead if not even the screen could be had.
     */
    private fun captureWholeChart(then: (Bitmap) -> Unit) {
        val screen = captureChart()
        if (screen == null) {
            Toast.makeText(this, R.string.share_failed, Toast.LENGTH_SHORT).show()
            return
        }
        capture?.cancel()
        capture = ChartCapture(web, screen) { capture = null; then(it) }.also { it.start() }
    }

    /** A picture of the whole chart for the share sheet, with a link to the same chart. */
    private fun shareChart() = captureWholeChart { bitmap ->
        val uri = bitmap.let {
            try {
                val dir = File(cacheDir, "shared").apply { mkdirs() }
                val file = File(dir, "wikitree-chart.png")
                file.outputStream().use { out -> it.compress(Bitmap.CompressFormat.PNG, 100, out) }
                FileProvider.getUriForFile(this, "$packageName.files", file)
            } catch (_: Exception) {
                null
            }
        }
        if (uri == null) {
            Toast.makeText(this, R.string.share_failed, Toast.LENGTH_SHORT).show()
            return@captureWholeChart
        }
        val title = chartTitle()
        val link = startUrl()
        val send = Intent(Intent.ACTION_SEND).apply {
            type = "image/png"
            putExtra(Intent.EXTRA_STREAM, uri)
            putExtra(Intent.EXTRA_SUBJECT, "WikiTree $title")
            putExtra(Intent.EXTRA_TEXT, "$title\n$link")
            clipData = ClipData.newRawUri(title, uri)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        startActivity(Intent.createChooser(send, getString(R.string.share_title)))
    }

    /** Show [id] in Tree App [view], switching in place when the Tree Apps page is already open. */
    private fun show(id: String, view: String) {
        if (id.isBlank()) {
            currentView = view
            save()
            updateBar()
            askPerson()
            return
        }
        val v = view.ifBlank { defaultView }
        addToTrail(id, v)
        val hash = "#name=${Uri.encode(id)}&view=${Uri.encode(v)}"
        // After a failed load the WebView holds only its error page, so a hash change can't work.
        val onAppsPage = !loadFailed && !stale &&
            Uri.parse(web.url ?: "").let { it.host == SITE_HOST && it.path?.startsWith("/apps") == true }
        if (onAppsPage) {
            // The Tree Apps page listens for hash changes and redraws without a reload. If it is
            // still loading, the hash is applied again once it is up.
            pendingHash = hash.removePrefix("#")
            web.evaluateJavascript("location.hash = ${JSONObject.quote(hash)}", null)
        } else {
            loadAfresh("$APPS_URL${Uri.encode(id)}$hash")
        }
    }

    /**
     * "Log out of WikiTree": the Tree Apps logout (which also forgets saved data), then the
     * WikiTree cookies go, so the site is logged out too; then the start screen offers to log in.
     */
    private fun logOut() {
        if (people.loggingOut) return
        // The start screen, if showing, turns into the login button at once.
        people.loggingOut = true
        people.forgetPrivate()
        people.onChange?.invoke()
        if (started) showHome()
        forgetSaved()
        if (web.url == null) {
            // Just after launch, from the start screen, there is no page to log out in.
            deleteCookies()
        } else {
            // (timed by the bar, not the web view, which may be replaced if its page engine stops)
            var answered = false
            web.evaluateJavascript("window.__wtShellLogout && __wtShellLogout()") {
                if (!answered) {
                    answered = true
                    btnApp.postDelayed({ deleteCookies() }, 1000)
                }
            }
            // A page that is stuck never answers: the cookies go anyway.
            btnApp.postDelayed({
                if (!answered) {
                    answered = true
                    deleteCookies()
                }
            }, 5000)
        }
        // The watchlist belongs to the member who is leaving, so it goes too.
        watchlist.clear()
        Birthdays.refresh(this)
    }

    private fun deleteCookies() {
        CookieManager.getInstance().removeAllCookies {
            CookieManager.getInstance().flush()
            people.loggingOut = false
            people.onChange?.invoke()
            if (web.url != null) {
                // Again, for anything the page saved while it was logging out.
                forgetSaved()
                // An empty page, not the Tree Apps page: logged out, that only leads to WikiTree's
                // own login page, and a late answer to it could replace the session of a login
                // made meanwhile. The next chart chosen loads the Tree Apps page afresh.
                loggedIn = false
                pendingHash = null
                web.loadUrl("about:blank")
                stale = true
            }
        }
    }

    /** The page underneath was loaded while logged out, so it is loaded afresh before it is shown. */
    private var stale = false

    /**
     * Load [url] in full, even when only the part after # differs from the page that is open (the
     * web view would then just move within the page). What was asked for is applied again once the
     * page is up.
     */
    private fun loadAfresh(url: String) {
        stale = false
        pendingHash = Uri.parse(url).encodedFragment
        if (!loadFailed && web.url?.substringBefore('#') == url.substringBefore('#')) web.reload() else web.loadUrl(url)
    }

    private var forgetScript: androidx.webkit.ScriptHandler? = null

    /** After a logout, the time up to which shell.js must forget the Tree Apps' saved data. */
    private fun forgetJs(): String {
        val before = prefs.getLong(KEY_FORGET_SAVED, 0L)
        return if (before > 0) "window.__wtShellForgetBefore = $before;\n" else ""
    }

    private fun tellPageForget() {
        if (!WebViewFeature.isFeatureSupported(WebViewFeature.DOCUMENT_START_SCRIPT)) return
        forgetScript?.remove()
        forgetScript = forgetJs().takeIf { it.isNotEmpty() }
            ?.let { WebViewCompat.addDocumentStartJavaScript(web, it, setOf(SITE_ORIGIN)) }
    }

    /**
     * Have the Tree Apps page forget what it has saved up to now. Kept until the page says it is
     * done (see refreshState), as no page may be open, or the app may be closed before one is.
     */
    private fun forgetSaved() {
        prefs.edit().putLong(KEY_FORGET_SAVED, System.currentTimeMillis()).apply()
        tellPageForget()
    }

    private fun showMenu(anchor: View) {
        val menu = PopupMenu(this, anchor)
        val m = menu.menu
        if (currentId.isNotBlank()) m.add(0, 9, 0, R.string.menu_home)
        if (!loggedIn) m.add(0, 1, 0, R.string.menu_login)
        m.add(0, 2, 1, R.string.menu_reload)
        if (currentId.isNotBlank()) m.add(0, 3, 2, R.string.menu_profile)
        if (currentId.isNotBlank()) m.add(0, 11, 2, R.string.menu_listen)
        m.add(0, 7, 3, R.string.menu_share)
        m.add(0, 10, 3, R.string.menu_print)
        m.add(0, 4, 3, R.string.menu_browser)
        m.add(0, 8, 3, R.string.menu_people)
        m.add(0, 5, 4, if (showBars) R.string.menu_hide_bars else R.string.menu_show_bars)
        if (resources.configuration.smallestScreenWidthDp < 600) {
            m.add(0, 6, 5, R.string.menu_auto_landscape).setCheckable(true)
                .setChecked(prefs.getBoolean(KEY_AUTO_ROTATE, true))
            m.add(0, 14, 5, R.string.menu_home_landscape).setCheckable(true)
                .setChecked(prefs.getBoolean(KEY_HOME_LANDSCAPE, false))
        }
        m.add(0, 13, 6, R.string.menu_privacy)
        if (loggedIn) m.add(0, 1, 6, R.string.menu_logout)
        // Greyed out at the bottom, so testers can say which build they have, e.g. "Version 1.0 (583420)".
        m.add(0, 12, 6, appVersion(this)).isEnabled = false
        menu.setOnMenuItemClickListener {
            when (it.itemId) {
                1 -> if (loggedIn) {
                    logOut()
                } else {
                    // The same native form as the start screen's button.
                    WikiTreeLogin(this) { web.reload() }.show()
                }
                2 -> if (loadFailed) retryLoad() else web.reload()
                3 -> openInSheet(Uri.parse("https://www.wikitree.com/wiki/${Uri.encode(currentId)}"))
                11 -> WikiTreeSheet(this).show(Uri.parse("https://www.wikitree.com/wiki/${Uri.encode(currentId)}"), listen = true)
                4 -> openInBrowser()
                7 -> shareChart()
                10 -> printChart()
                8 -> showPeople()
                13 -> openInSheet(Uri.parse(PRIVACY_POLICY_URL))
                9 -> showHome()
                14 -> toggleHomeLandscape()
                6 -> {
                    prefs.edit().putBoolean(KEY_AUTO_ROTATE, !prefs.getBoolean(KEY_AUTO_ROTATE, true)).apply()
                    applyOrientation()
                }
                5 -> {
                    showBars = !showBars
                    web.evaluateJavascript("window.__wtShellSetBars && __wtShellSetBars($showBars)", null)
                }
            }
            true
        }
        menu.show()
    }

    // ---- Helpers ---------------------------------------------------------------------------

    private fun startUrl(): String =
        if (currentId.isBlank()) APPS_URL
        else "$APPS_URL${Uri.encode(currentId)}#name=${Uri.encode(currentId)}&view=${Uri.encode(currentView.ifBlank { defaultView })}"

    /** The WikiTree ID in a profile link such as https://www.wikitree.com/wiki/Windsor-1, or null. */
    private fun profileId(uri: Uri): String? {
        if (uri.host != SITE_HOST) return null
        val parts = uri.pathSegments
        if (parts.size != 2 || parts[0] != "wiki") return null
        return parts[1].takeIf { PROFILE_ID.matches(it) }
    }

    /** A link from another app that the shell opens itself: a Tree App, or a person's profile. */
    private fun isShellLink(uri: Uri) = isTreeAppsUrl(uri) || profileId(uri) != null

    private fun isTreeAppsUrl(uri: Uri) = uri.host == SITE_HOST && uri.path?.startsWith("/apps") == true

    /** True for a WikiTree site page that is neither a Tree App nor part of logging in. */
    private fun shouldReturnToTree(uri: Uri): Boolean {
        if (uri.host != SITE_HOST || isTreeAppsUrl(uri)) return false
        val text = uri.toString().lowercase()
        return !text.contains("login") && !text.contains("password")
    }

    /**
     * wikitree.com pages open in [WikiTreeSheet], with the member's WikiTree login; other sites in a
     * Custom Tab.
     */
    private fun openInSheet(uri: Uri) {
        val host = uri.host.orEmpty()
        if (host == "wikitree.com" || host.endsWith(".wikitree.com")) {
            WikiTreeSheet(this).show(uri)
            return
        }
        try {
            CustomTabsIntent.Builder()
                .setShowTitle(true)
                .setDefaultColorSchemeParams(
                    CustomTabColorSchemeParams.Builder().setToolbarColor(getColor(R.color.wt_green)).build()
                )
                .build()
                .launchUrl(this, uri)
        } catch (_: ActivityNotFoundException) {
            openExternally(uri)
        }
    }

    /**
     * The page on screen, in the phone's default browser (Firefox, Chrome and so on), where the
     * WikiTree Browser Extension can run; it can't inside the app. The Tree Apps page keeps the
     * person and the app in its address, so the browser opens the same chart. After a failed load
     * the WebView holds no WikiTree address, so the chart's own link is used instead.
     */
    private fun openInBrowser() {
        val page = web.url?.let(Uri::parse)?.takeIf { it.host == SITE_HOST }
        openExternally(page ?: Uri.parse(startUrl()))
    }

    private fun openExternally(uri: Uri) = openOutside(this, uri)

    /** Android 15 draws apps edge to edge; keep the bar and page clear of the status and nav bars. */
    private fun applySystemBarInsets(root: View) {
        root.setOnApplyWindowInsetsListener { v, insets ->
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                val bars = insets.getInsets(WindowInsets.Type.systemBars() or WindowInsets.Type.ime())
                v.setPadding(bars.left, bars.top, bars.right, bars.bottom)
            } else {
                @Suppress("DEPRECATION")
                v.setPadding(
                    insets.systemWindowInsetLeft, insets.systemWindowInsetTop,
                    insets.systemWindowInsetRight, insets.systemWindowInsetBottom,
                )
            }
            insets
        }
    }

    companion object {
        private const val SITE_HOST = "www.wikitree.com"
        private const val SITE_ORIGIN = "https://www.wikitree.com"
        private const val APPS_URL = "https://www.wikitree.com/apps/"
        private const val KEY_ID = "id"
        private const val KEY_VIEW = "view"
        private const val KEY_HANDLED_STAMP = "handledStamp"

        /** When this process last opened a link at start-up (elapsedRealtime), or 0. */
        private var lastLinkAt = 0L

        /** The profile page a link from another app has open, or null. */
        private var lastProfile: Uri? = null

        /** "Windsor-1": no colon (that would be a Help:, Space: or Category: page), then -number. */
        private val PROFILE_ID = Regex("[^:/]+-\\d+")
        private const val KEY_STARTED = "started"
        private const val KEY_AUTO_ROTATE = "autoRotate"
        private const val KEY_HOME_LANDSCAPE = "homeLandscape"
        private const val KEY_FORGET_SAVED = "forgetSavedBefore"
        private const val REQ_FILE = 1
        private const val REQ_NOTIFY = 2
        /** The "Change person" home-screen shortcut opens the People screen. */
        private const val ACTION_PEOPLE = LinkActivity.ACTION_PEOPLE

    }
}

/**
 * Open an address outside the app. WikiTree's own go to the phone's browser by name: this app is
 * set to open those links itself, so Android would hand them straight back.
 */
internal fun openOutside(activity: Activity, uri: Uri) {
    val intent = Intent(Intent.ACTION_VIEW, uri)
    val host = uri.host.orEmpty()
    if (uri.scheme == "https" && (host == "wikitree.com" || host.endsWith(".wikitree.com"))) {
        // What a browser answers to: any web address at all.
        intent.selector = Intent(Intent.ACTION_VIEW, Uri.fromParts("https", "", null))
            .addCategory(Intent.CATEGORY_BROWSABLE)
    }
    try {
        activity.startActivity(intent)
    } catch (_: ActivityNotFoundException) {
    }
}

/** The app's privacy policy (it links on to WikiTree's); the app stores link to the same page. */
internal const val PRIVACY_POLICY_URL = "https://www.wikitree.com/wiki/Space:WikiTree_Tree_Apps_Privacy_Policy"

/** "Version 1.0 (583420)": the version and build number the store upload workflow gave this build, for the ⋮ menu and the login screen, so testers can say which build they have. */
internal fun appVersion(context: Context): String = try {
    val info = context.packageManager.getPackageInfo(context.packageName, 0)
    context.getString(
        R.string.menu_version, info.versionName.orEmpty(), PackageInfoCompat.getLongVersionCode(info).toString(),
    )
} catch (e: Exception) {
    ""
}
