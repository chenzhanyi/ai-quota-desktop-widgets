package com.aiquota.remote

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.media.AudioAttributes
import android.media.RingtoneManager
import android.os.Build
import android.os.Bundle

/**
 * Official Android 16/17 Live Updates (Promoted Ongoing Notifications) + High-Priority Heads-Up Notifier.
 *
 * Strictly follows developer.android.com Live Updates criteria:
 * - POST_PROMOTED_NOTIFICATIONS permission + Settings.ACTION_MANAGE_APP_PROMOTED_NOTIFICATIONS
 * - Notification.ProgressStyle with Segment + setOngoing(true) + setShortCriticalText(<=7 chars)
 * - android.requestPromotedOngoing = true, NO custom RemoteViews, NO colorized, NO group summary
 * - Exposes live hasPromotableCharacteristics() + canPostPromotedNotifications() diagnostics
 */
class LiveIslandNotifier(private val context: Context) {
    companion object {
        const val CHANNEL_KEEPALIVE = "aiquota_keepalive"
        // v2 channel guarantees fresh IMPORTANCE_HIGH + sound + vibration + public lockscreen visibility
        const val CHANNEL_TASKS = "aiquota_live_tasks_v2"
        const val NOTIF_KEEPALIVE_ID = 1001
        const val NOTIF_LIVE_TASK_ID = 2001
    }

    private val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

    init {
        val keepalive = NotificationChannel(
            CHANNEL_KEEPALIVE,
            "遠程保活連線",
            NotificationManager.IMPORTANCE_MIN,
        ).apply {
            setShowBadge(false)
            description = "維持與 Mac 的端對端加密中繼長連線"
        }

        val soundUri = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION)
        val audioAttrs = AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_NOTIFICATION)
            .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
            .build()

        val tasks = NotificationChannel(
            CHANNEL_TASKS,
            "AI 任務即時提醒與原子島",
            NotificationManager.IMPORTANCE_HIGH,
        ).apply {
            enableVibration(true)
            vibrationPattern = longArrayOf(0, 180, 90, 180)
            setSound(soundUri, audioAttrs)
            lockscreenVisibility = Notification.VISIBILITY_PUBLIC
            description = "任務完成、問卷作答與權限裁定（橫幅彈出＋支援 Android 16/17 原生即時更新上島）"
        }
        nm.createNotificationChannel(keepalive)
        nm.createNotificationChannel(tasks)
    }

    fun buildKeepaliveNotification(macOnline: Boolean, macName: String): Notification {
        val intent = PendingIntent.getActivity(
            context, 0,
            Intent(context, MainActivity::class.java),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val text = if (macOnline) "已加密連線 · $macName" else "等待 $macName 上線…"
        return Notification.Builder(context, CHANNEL_KEEPALIVE)
            .setSmallIcon(android.R.drawable.stat_notify_sync)
            .setContentTitle("AI 額度遠程膠囊")
            .setContentText(text)
            .setOngoing(true)
            .setContentIntent(intent)
            .build()
    }

    fun buildTaskNotification(task: RemoteTask, pendingCount: Int, silent: Boolean): Notification {
        val targetActivity = if (task.kind == "done") MainActivity::class.java else QuickAnswerActivity::class.java
        val openIntent = Intent(context, targetActivity).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
            putExtra("task_id", task.id)
        }
        val pi = PendingIntent.getActivity(
            context, 1, openIntent,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )

        val providerName = task.providerTitle.ifEmpty { task.provider }
        val statusText = when (task.kind) {
            "done" -> "任務已完成"
            "ask" -> "等待作答 (${task.questions.size} 題)"
            "approval" -> "需要權限裁定"
            else -> "請查看任務"
        }
        // Android 16/17 status-bar Live Update chip requires concise text (<= 7 chars)
        val shortChip = when (task.kind) {
            "done" -> "已完成"
            "ask" -> "待作答"
            "approval" -> "待裁定"
            else -> "有提醒"
        }
        val bodyText = when (task.kind) {
            "ask" -> task.questions.firstOrNull()?.question ?: "點擊展開問卷作答"
            "approval" -> task.detail.ifEmpty { "點開檢視並決定是否拒絕本次操作" }
            "done" -> "點擊查看或關閉提醒"
            else -> task.detail.ifEmpty { "點擊檢視詳情" }
        }

        val isInteractiveOngoing = task.kind != "done"
        val builder = Notification.Builder(context, CHANNEL_TASKS)
            .setSmallIcon(android.R.drawable.ic_dialog_info)
            .setContentTitle("$providerName · $statusText")
            .setContentText(bodyText)
            .setContentIntent(pi)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .setOnlyAlertOnce(silent)
            .setAutoCancel(!isInteractiveOngoing)
            .setOngoing(isInteractiveOngoing)

        if (pendingCount > 1) {
            builder.setSubText("共 $pendingCount 項待處理")
        }

        // Official Android 16/17 Live Updates (Promoted Ongoing)
        if (Build.VERSION.SDK_INT >= 36) {
            val progressStyle = Notification.ProgressStyle()
                .addProgressSegment(Notification.ProgressStyle.Segment(100).setColor(providerColor(task.provider)))
                .setProgress(if (task.kind == "done") 100 else 50)
                .setStyledByProgress(false)
            val extras = Bundle().apply {
                putBoolean("android.requestPromotedOngoing", isInteractiveOngoing)
            }
            builder
                .setStyle(progressStyle)
                .setShortCriticalText(shortChip)
                .addExtras(extras)
        }

        return builder.build()
    }

    fun showTaskLiveIsland(task: RemoteTask, pendingCount: Int, silent: Boolean = false) {
        val notification = buildTaskNotification(task, pendingCount, silent)
        nm.notify(NOTIF_LIVE_TASK_ID, notification)
    }

    fun canPostLiveIsland(): Boolean {
        return if (Build.VERSION.SDK_INT >= 36) {
            runCatching { nm.canPostPromotedNotifications() }.getOrDefault(false)
        } else {
            false
        }
    }

    /**
     * Checks Android 16/17 official structural promotion compliance on a sample notification.
     */
    fun diagnosticSummary(): String {
        val sdk = Build.VERSION.SDK_INT
        val brand = "${Build.MANUFACTURER} ${Build.MODEL}".trim()
        if (sdk < 36) {
            return "$brand · SDK $sdk（原生即時更新需 Android 16+ / SDK 36+）"
        }
        val perm = canPostLiveIsland()
        val sample = RemoteTask(
            id = "diag",
            provider = "claude",
            providerTitle = "Claude",
            kind = "ask",
            source = "MCP",
            session = "test",
            questions = listOf(RemoteQuestion(id = "q1", question = "Diag")),
        )
        val notif = buildTaskNotification(sample, 1, silent = true)
        val promotable = runCatching { notif.hasPromotableCharacteristics() }.getOrDefault(false)
        return "$brand · SDK $sdk · 結構合規:${if (promotable) "✓" else "✗"} · 上島權限:${if (perm) "✓" else "✗"}"
    }

    fun clearLiveTask() {
        nm.cancel(NOTIF_LIVE_TASK_ID)
    }

    private fun providerColor(provider: String): Int = when (provider.lowercase()) {
        "claude" -> Color.parseColor("#D97757")
        "codex" -> Color.parseColor("#10A37F")
        "deepseek" -> Color.parseColor("#4D6BFE")
        "antigravity" -> Color.parseColor("#4285F4")
        "grok" -> Color.parseColor("#E5E7EB")
        else -> Color.parseColor("#6366F1")
    }
}
