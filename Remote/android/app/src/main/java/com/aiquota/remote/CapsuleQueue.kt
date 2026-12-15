package com.aiquota.remote

/** Deliberately omits prompts, project paths and answers from the cross-app window. */
internal data class CapsuleItem(
    val id: String, val provider: String, val kind: String, val until: Long = Long.MAX_VALUE,
    val count: Int = 1,
) {
    val label get() = when (kind) {
        "running" -> "執行中"
        "done" -> "已完成"
        "ask" -> "等待回覆"
        "approval" -> "權限請求"
        "test" -> "測試提醒"
        else -> "請查看"
    }
}

/** One visible island, independent of system notifications. Invoked on the service main thread. */
internal class CapsuleQueue {
    private var pending = emptyList<CapsuleItem>()
    private var transient: CapsuleItem? = null
    private val running = linkedMapOf<String, CapsuleItem>()
    private val folded = mutableSetOf<String>()

    fun sync(tasks: List<RemoteTask>, newCompletion: RemoteTask?, now: Long) {
        pending = tasks.filter { it.kind != "done" }.distinctBy { it.id }.map {
            CapsuleItem(it.id, it.provider, it.kind, it.expires?.let { end -> (end * 1000).toLong() } ?: Long.MAX_VALUE)
        }
        folded.retainAll(pending.map { it.id }.toSet() + running.keys)
        if (pending.any { it.until > now }) transient = null
        else if (newCompletion != null) {
            transient = CapsuleItem(newCompletion.id, newCompletion.provider, "done", now + 3500)
        } else if (transient?.kind == "done" && tasks.none { it.id == transient?.id }) transient = null
    }

    fun start(request: String, provider: String, until: Long) {
        running.putIfAbsent(request, CapsuleItem(request, provider, "running", until))
    }

    fun stop(request: String) {
        running.remove(request)
        folded.remove(request)
    }

    fun test(now: Long) {
        if (pending.none { it.until > now }) transient = CapsuleItem("local-test", "codex", "test", now + 3500)
    }

    fun fold(item: CapsuleItem) {
        if (item == transient) transient = null else folded.add(item.id)
    }

    fun current(now: Long): CapsuleItem? {
        running.entries.removeAll { it.value.until <= now }
        val active = pending.filter { it.until > now }
        active.firstOrNull { it.id !in folded }?.let { return it.copy(count = active.size) }
        transient?.takeIf { it.until > now }?.let { return it }
        return running.values.lastOrNull { it.id !in folded }?.copy(count = running.size)
    }

    fun clear() {
        pending = emptyList()
        running.clear()
        folded.clear()
        transient = null
    }
}
