package com.aiquota.remote

import android.content.Intent
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.darkColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.delay

/**
 * Pop-over answer sheet: tapping the floating capsule or the task notification opens this translucent
 * activity on top of whatever app is in the foreground, so you can answer / deny without switching apps.
 */
class QuickAnswerActivity : ComponentActivity() {
    private var taskId by mutableStateOf<String?>(null)

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setShowWhenLocked(true)
        taskId = intent?.getStringExtra("task_id")
        setContent {
            MaterialTheme(
                colorScheme = darkColorScheme(background = Ink.Bg, surface = Ink.Surface, primary = Ink.Violet, onSurface = Ink.Text),
            ) {
                QuickSheet(
                    taskId = taskId,
                    onClose = { finish() },
                    onOpenApp = {
                        startActivity(Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP))
                        finish()
                    },
                )
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        taskId = intent.getStringExtra("task_id")
    }
}

@Composable
private fun QuickSheet(taskId: String?, onClose: () -> Unit, onOpenApp: () -> Unit) {
    val state by RemoteStateBus.state.collectAsState()
    var visible by remember { mutableStateOf(false) }
    var closing by remember { mutableStateOf(false) }
    val task = state.tasks.firstOrNull { it.id == taskId } ?: state.tasks.firstOrNull { it.kind != "done" }
    val others = state.tasks.count { it.kind != "done" && it.id != task?.id }

    fun dismiss() {
        if (closing) return
        closing = true
        visible = false
    }

    LaunchedEffect(Unit) { visible = true }
    LaunchedEffect(closing) {
        if (closing) {
            delay(230)
            onClose()
        }
    }
    // The task was answered / closed on the Mac → say so briefly, then leave.
    LaunchedEffect(task == null) {
        if (task == null) {
            delay(1400)
            dismiss()
        }
    }
    BackHandler { dismiss() }

    Box(
        Modifier
            .fillMaxSize()
            .background(Color.Black.copy(alpha = if (visible) 0.55f else 0f))
            .clickable(interactionSource = remember { MutableInteractionSource() }, indication = null) { dismiss() },
        contentAlignment = Alignment.BottomCenter,
    ) {
        AnimatedVisibility(
            visible = visible,
            enter = slideInVertically(tween(260)) { it } + fadeIn(tween(200)),
            exit = slideOutVertically(tween(200)) { it } + fadeOut(tween(160)),
        ) {
            Column(
                Modifier
                    .fillMaxWidth()
                    .statusBarsPadding()
                    .clip(RoundedCornerShape(topStart = 30.dp, topEnd = 30.dp))
                    .background(Ink.Bg)
                    .border(1.dp, Ink.StrokeStrong, RoundedCornerShape(topStart = 30.dp, topEnd = 30.dp))
                    // swallow taps so they don't dismiss
                    .clickable(interactionSource = remember { MutableInteractionSource() }, indication = null) {}
                    .navigationBarsPadding()
                    .imePadding()
                    .padding(horizontal = 14.dp)
                    .padding(top = 10.dp, bottom = 14.dp),
            ) {
                Box(
                    Modifier
                        .align(Alignment.CenterHorizontally)
                        .width(38.dp)
                        .height(4.dp)
                        .clip(RoundedCornerShape(2.dp))
                        .background(Ink.StrokeStrong),
                )
                Spacer(Modifier.height(12.dp))
                Column(Modifier.weight(1f, fill = false).verticalScroll(rememberScrollState())) {
                    if (task != null) {
                        TaskCard(
                            task = task,
                            macLocked = state.macLocked,
                            allowLockedReplies = state.allowLockedReplies,
                            onFinished = { dismiss() },
                        )
                    } else {
                        Text(
                            "這則提醒已經處理完了",
                            color = Ink.TextDim, fontSize = 14.sp, fontWeight = FontWeight.Medium,
                            modifier = Modifier.fillMaxWidth().padding(vertical = 28.dp),
                        )
                    }
                }
                Spacer(Modifier.height(10.dp))
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(
                        if (others > 0) "還有 $others 項待處理" else "",
                        color = Ink.TextDim, fontSize = 12.sp, modifier = Modifier.weight(1f),
                    )
                    Text(
                        "在 App 中開啟",
                        color = Ink.Violet, fontSize = 12.5.sp, fontWeight = FontWeight.SemiBold,
                        modifier = Modifier
                            .clip(RoundedCornerShape(999.dp))
                            .clickable { onOpenApp() }
                            .padding(horizontal = 12.dp, vertical = 6.dp),
                    )
                }
            }
        }
    }
}
