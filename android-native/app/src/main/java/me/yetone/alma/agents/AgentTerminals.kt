package me.yetone.alma.agents

import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.launch
import me.yetone.alma.app.AppModel
import me.yetone.alma.design.AlertButton
import me.yetone.alma.design.IosAlert
import me.yetone.alma.design.MenuItem
import me.yetone.alma.support.ErrorText
import me.yetone.alma.support.Haptics

/** Which side of a pane its new terminal opens on, in herdr's words. */
enum class TerminalSide(val raw: String, val title: String, val symbol: String) {
    Right("right", "Split Right", "rectangle.split.2x1"),
    Down("down", "Split Down", "rectangle.split.1x2"),
}

/** What herdr is asked for a plain shell beside a pane. The pane stays the
 *  one in front on the computer: only this phone opens the new one. */
internal fun splitParams(beside: String, side: TerminalSide, cwd: String?): Map<String, Any?> = buildMap {
    put("target_pane_id", beside)
    put("direction", side.raw)
    put("focus", false)
    if (!cwd.isNullOrEmpty()) put("cwd", cwd)
}

/** What a new terminal beside a pane, or one being closed, has to show.
 *  Panes are named as the merged list knows them ([HerdrScope.scoped]). */
class TerminalActions(private val app: AppModel, private val run: CoroutineScope) {
    data class Closing(val id: String, val name: String)

    /** The terminal that waits for a yes before it closes. */
    var closing by mutableStateOf<Closing?>(null)
    internal var splitError by mutableStateOf<String?>(null)
    internal var closeError by mutableStateOf<String?>(null)
    private var busy = false

    /** Opens a plain shell beside the pane, in its folder, and its page. */
    fun split(id: String, side: TerminalSide) {
        val (scope, local) = HerdrScope.split(id)
        val agents = app.agents(scope) ?: return
        if (busy) return
        busy = true
        Haptics.impact(Haptics.Impact.Light)
        run.launch {
            try {
                val made = agents.splitTerminal(local, side) ?: return@launch
                app.requestedPush = true
                app.requestedThreadId = AgentRoute.pane(HerdrScope.scoped(made, scope))
            } catch (e: CancellationException) {
                throw e
            } catch (e: Throwable) {
                Haptics.notify(Haptics.Notify.Error)
                splitError = ErrorText.of(e, e.toString())
            } finally {
                busy = false
            }
        }
    }

    internal fun close(id: String, closed: () -> Unit) {
        val (scope, local) = HerdrScope.split(id)
        val agents = app.agents(scope) ?: return
        Haptics.notify(Haptics.Notify.Warning)
        run.launch {
            try {
                agents.closeTerminal(local)
                closed()
            } catch (e: CancellationException) {
                throw e
            } catch (e: Throwable) {
                Haptics.notify(Haptics.Notify.Error)
                closeError = ErrorText.of(e, e.toString())
            }
        }
    }

    /** New Terminal ▸ Split Right / Split Down, beside a pane. */
    fun newItem(id: String): MenuItem = MenuItem(
        "New Terminal", "terminal",
        children = TerminalSide.entries.map { side -> MenuItem(side.title, side.symbol) { split(id, side) } },
    )

    fun closeItem(id: String, name: String): MenuItem =
        MenuItem("Close Terminal", "xmark", destructive = true) { closing = Closing(id, name) }
}

/** The question before a terminal closes, and what went wrong. */
@Composable
fun TerminalDialogs(actions: TerminalActions, closed: () -> Unit = {}) {
    actions.closing?.let { t ->
        IosAlert(
            "Close “${t.name}”?",
            "What runs in this terminal stops. Everything else in its tab stays open.",
            listOf(
                AlertButton("Cancel", AlertButton.Role.Cancel),
                AlertButton("Close Terminal", AlertButton.Role.Destructive) { actions.close(t.id, closed) },
            ),
            onDismiss = { actions.closing = null },
        )
    }
    actions.splitError?.let { e ->
        IosAlert("Couldn't open a terminal", e, listOf(AlertButton("OK", AlertButton.Role.Cancel)), onDismiss = { actions.splitError = null })
    }
    actions.closeError?.let { e ->
        IosAlert("Couldn't close the terminal", e, listOf(AlertButton("OK", AlertButton.Role.Cancel)), onDismiss = { actions.closeError = null })
    }
}
