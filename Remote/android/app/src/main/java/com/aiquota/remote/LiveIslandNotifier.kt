package com.aiquota.remote

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.BroadcastReceiver
import android.media.AudioAttributes
import android.media.RingtoneManager
import android.os.Build
import android.os.Bundle

/** Ordinary task alerts and separate, user-initiated Android Live Updates. */
class LiveIslandNotifier(private val context: Context) {
    companion object {
        const val CHANNEL_KEEPALIVE = "aiquota_keepalive"
        const val CHANNEL_TASKS = "aiquota_live_tasks_v2"
        private const val CHANNEL_RUNNING = "aiquota_running_commands"
        private const val NOTIF_RUNNING_ID = 2004
        const val ACTIVE_REQUEST = "active_request"
        const val NOTIF_KEEPALIVE_ID = 1001
        const val NOTIF_LIVE_TASK_ID = 2001
        private const val NOTIF_TEST_ID = 2002
        private const val NOTIF_DONE_ID = 2003
    }

    private val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

    init {
        val keepalive = NotificationChannel(
            CHANNEL_KEEPALIVE,
            "遠端連線狀態",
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
            "AI 任務提醒",
            NotificationManager.IMPORTANCE_HIGH,
        ).apply {
            enableVibration(true)
            vibrationPattern = longArrayOf(0, 180, 90, 180)
            setSound(soundUri, audioAttrs)
            lockscreenVisibility = Notification.VISIBILITY_PRIVATE
            description = "任務完成、待回覆問題與權限請求"
        }
        nm.createNotificationChannel(keepalive)
        nm.createNotificationChannel(tasks)
        if (Build.VERSION.SDK_INT >= 36) nm.createNotificationChannel(
            NotificationChannel(CHANNEL_RUNNING, "遠端任務進度", NotificationManager.IMPORTANCE_LOW).apply {
                description = "只追蹤從這支手機啟動、正在執行的任務"
                setShowBadge(false)
            }
        )
    }

    fun buildKeepaliveNotification(macOnline: Boolean, macName: String): Notification {
        val intent = PendingIntent.getActivity(
            context, 0,
            Intent(context, MainActivity::class.java),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val text = if (macOnline) "已加密連線 · $macName" else "等待 $macName 上線…"
        return Notification.Builder(context, CHANNEL_KEEPALIVE)
            .setSmallIcon(R.drawable.ic_stat_capsule)
            .setContentTitle("AI 額度遠端膠囊")
            .setContentText(text)
            .setOngoing(true)
            .setContentIntent(intent)
            .build()
    }

    fun buildTaskNotification(task: RemoteTask, pendingCount: Int, silent: Boolean): Notification {
        val targetActivity = if (task.kind == "done" || task.id == "local-test") MainActivity::class.java else QuickAnswerActivity::class.java
        val openIntent = Intent(context, targetActivity).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
            putExtra("task_id", task.id)
        }
        val pi = PendingIntent.getActivity(
            context, notificationId(task), openIntent,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )

        val providerName = task.providerTitle.ifEmpty { task.provider }
        val statusText = when (task.kind) {
            "done" -> "任務已完成"
            "ask" -> "等待作答 (${task.questions.size} 題)"
            "approval" -> "權限請求"
            else -> "請查看任務"
        }
        val bodyText = when (task.kind) {
            "ask" -> task.questions.firstOrNull()?.question ?: "點擊展開問卷作答"
            "approval" -> task.detail.ifEmpty { "點開檢視並決定是否拒絕本次操作" }
            "done" -> "點擊查看或關閉提醒"
            else -> task.detail.ifEmpty { "點擊檢視詳情" }
        }

        val isInteractiveOngoing = task.kind != "done" && task.id != "local-test"
        val builder = Notification.Builder(context, CHANNEL_TASKS)
            .setSmallIcon(R.drawable.ic_stat_capsule)
            .setContentTitle("$providerName · $statusText")
            .setContentText(bodyText)
            .setContentIntent(pi)
            .setVisibility(Notification.VISIBILITY_PRIVATE)
            .setOnlyAlertOnce(silent)
            .apply { if (task.id == "local-test") setTimeoutAfter(4000L) }
            .setAutoCancel(!isInteractiveOngoing)
            .setOngoing(isInteractiveOngoing)

        ProviderIcons.get(task.provider)?.let { builder.setLargeIcon(it) }
        if (isInteractiveOngoing && pendingCount > 1) {
            builder.setSubText("共 $pendingCount 項待處理")
        }

        return builder.build()
    }

    private fun notificationId(task: RemoteTask) = when {
        task.id == "local-test" -> NOTIF_TEST_ID
        task.kind == "done" -> NOTIF_DONE_ID
        else -> NOTIF_LIVE_TASK_ID
    }

    fun clearCompletion() = nm.cancel(NOTIF_DONE_ID)

    fun showTaskLiveIsland(task: RemoteTask, pendingCount: Int, silent: Boolean = false) {
        val notification = buildTaskNotification(task, pendingCount, silent)
        nm.notify(notificationId(task), notification)
    }

    fun canPostLiveIsland(): Boolean {
        return if (Build.VERSION.SDK_INT >= 36) {
            runCatching { nm.canPostPromotedNotifications() }.getOrDefault(false)
        } else {
            false
        }
    }

    // Only a matching "started" receipt for a command issued by this phone can start tracking.
    // Neither the prompt, the conversation title nor the message history leaves the app.
    internal fun buildRunning(request: String, provider: String, remainingMs: Long): Notification {
        val open = Intent(context, MainActivity::class.java).apply {
            identifier = request
            putExtra(ACTIVE_REQUEST, request)
            flags = Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP
        }
        val flags = PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        val unpin = PendingIntent.getBroadcast(context, 0,
            Intent(context, UnpinReceiver::class.java).setIdentifier(request), flags)
        val builder = Notification.Builder(context, CHANNEL_RUNNING)
            .setSmallIcon(R.drawable.ic_stat_capsule)
            .setContentTitle("${providerLabel(provider)} · 執行中")
            .setContentText("Mac 正在處理遠端任務，輕觸查看對話。")
            .setUsesChronometer(true)
            .setVisibility(Notification.VISIBILITY_PRIVATE)
            .setOnlyAlertOnce(true)
            .setTimeoutAfter(remainingMs)
            .setContentIntent(PendingIntent.getActivity(context, 0, open, flags))
            .addAction(Notification.Action.Builder(null, "停止追蹤", unpin).build())
            .setOngoing(true)
        ProviderIcons.get(provider)?.let { builder.setLargeIcon(it) }
        if (Build.VERSION.SDK_INT >= 36) {
            builder.setShortCriticalText("執行中")
            // API 36.0 accepts the key but does not export the constant in android.jar.
            builder.addExtras(Bundle().apply { putBoolean("android.requestPromotedOngoing", true) })
        }
        return builder.build()
    }

    fun showRunning(request: String, provider: String, remainingMs: Long) {
        if (Build.VERSION.SDK_INT < 36 || remainingMs <= 0 || !nm.areNotificationsEnabled()) return
        nm.notify(request, NOTIF_RUNNING_ID, buildRunning(request, provider, remainingMs))
    }

    fun clearRunning(request: String) = nm.cancel(request, NOTIF_RUNNING_ID)

    fun clearAllRunning() {
        if (Build.VERSION.SDK_INT >= 36) {
            nm.activeNotifications.filter { it.id == NOTIF_RUNNING_ID }.forEach { clearRunning(it.tag) }
        }
    }

    class UnpinReceiver : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            val request = intent.identifier ?: return
            context.getSystemService(NotificationManager::class.java)?.cancel(request, NOTIF_RUNNING_ID)
        }
    }

    fun diagnosticSummary(): String {
        val device = "${Build.MANUFACTURER} ${Build.MODEL} · Android ${Build.VERSION.RELEASE}"
        if (Build.VERSION.SDK_INT < 36) return "$device\n系統即時更新需要 Android 16 以上。"
        val structure = buildRunning("sample", "codex", 1000L).hasPromotableCharacteristics()
        val active = nm.activeNotifications.filter { it.id == NOTIF_RUNNING_ID }
        val result = when {
            !nm.areNotificationsEnabled() -> "請先開啟系統通知"
            nm.getNotificationChannel(CHANNEL_RUNNING)?.importance == NotificationManager.IMPORTANCE_NONE -> "遠端任務進度通知已關閉"
            !canPostLiveIsland() -> "系統未允許即時更新"
            !structure -> "此系統不接受目前的通知樣式"
            active.isEmpty() -> "尚無追蹤中的任務"
            active.any { it.notification.flags and Notification.FLAG_PROMOTED_ONGOING != 0 } -> "系統已將任務提升為即時更新"
            else -> "系統目前使用一般通知"
        }
        return "$device\n$result。實際顯示位置由系統決定。"
    }

    fun clearLiveTask() = nm.cancel(NOTIF_LIVE_TASK_ID)
}
