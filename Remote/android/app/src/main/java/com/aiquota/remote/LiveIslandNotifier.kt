package com.aiquota.remote

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.os.Build

/**
 * Dual-mode notifier:
 * 1. Android 16+ (API 36 — OPPO ColorOS 17 Fluid Cloud & vivo OriginOS 6 Atomic Island):
 *    Uses official Notification.ProgressStyle + setRequestPromotedOngoing(true) + setShortCriticalText(...)
 *    so the OS promotes active AI tasks directly into the native status-bar capsule / island.
 * 2. Fallback (Android 10-15 or lock screen): high-priority interactive alert opening the dark task sheet.
 */
class LiveIslandNotifier(private val context: Context) {
    companion object {
        const val CHANNEL_KEEPALIVE = "aiquota_keepalive"
        const val CHANNEL_TASKS = "aiquota_live_tasks"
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
        val tasks = NotificationChannel(
            CHANNEL_TASKS,
            "AI 任務膠囊與原子島通知",
            NotificationManager.IMPORTANCE_HIGH,
        ).apply {
            enableVibration(true)
            description = "任務完成、問卷作答與權限裁定（支援 OPPO 流體雲 / vivo 原子島）"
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

    fun showTaskLiveIsland(task: RemoteTask, pendingCount: Int) {
        val openIntent = Intent(context, MainActivity::class.java).apply {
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
        // Android 16/17 status-bar Live Update chip prefers concise text (<= 7 chars)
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

        val builder = Notification.Builder(context, CHANNEL_TASKS)
            .setSmallIcon(android.R.drawable.ic_dialog_info)
            .setContentTitle("$providerName · $statusText")
            .setContentText(bodyText)
            .setColor(providerColor(task.provider))
            .setContentIntent(pi)
            .setCategory(Notification.CATEGORY_STATUS)
            .setOnlyAlertOnce(false)
            .setAutoCancel(task.kind == "done")
            .setOngoing(task.kind != "done")

        if (pendingCount > 1) {
            builder.setSubText("還有 $pendingCount 項待處理")
        }

        // Android 16 / 17 Live Updates API -> OPPO ColorOS 17 Fluid Cloud & vivo OriginOS 6 Atomic Island
        // Satisfies Android 16 Promoted Ongoing requirements (ongoing + ProgressStyle + shortCriticalText + extra).
        if (Build.VERSION.SDK_INT >= 36) {
            val progressStyle = Notification.ProgressStyle()
                .addProgressSegment(Notification.ProgressStyle.Segment(100).setColor(providerColor(task.provider)))
                .setProgress(if (task.kind == "done") 100 else 60)
                .setStyledByProgress(false)
            val liveExtras = android.os.Bundle().apply {
                putBoolean("android.requestPromotedOngoing", task.kind != "done")
            }
            builder
                .setStyle(progressStyle)
                .setShortCriticalText(shortChip)
                .addExtras(liveExtras)
        }

        nm.notify(NOTIF_LIVE_TASK_ID, builder.build())
    }

    fun canPostLiveIsland(): Boolean {
        return if (Build.VERSION.SDK_INT >= 36) {
            runCatching { nm.canPostPromotedNotifications() }.getOrDefault(false)
        } else {
            false
        }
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
