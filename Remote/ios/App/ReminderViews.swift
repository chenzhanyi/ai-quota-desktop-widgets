import SwiftUI

@MainActor
struct ReminderListView: View {
    @ObservedObject var store: Reminders
    let icons: [String: CGImage]

    var body: some View {
        NavigationStack {
            List {
                ForEach(store.entries.filter { $0.task.kind != "done" }) { row($0) }
                ForEach(store.entries.filter { $0.task.kind == "done" }) { row($0) }
            }
            .scrollDismissesKeyboard(.interactively)
            .overlay {
                if store.entries.isEmpty {
                    ContentUnavailableView("目前沒有提醒", systemImage: "bell",
                        description: Text(store.online ? "Mac 上的新問題和完成提醒會顯示在這裡。" : "連上 Mac 後會同步待處理的任務。"))
                        .accessibilityIdentifier("empty-reminders")
                }
            }
            .navigationTitle("提醒")
            .alert("請在 Mac 核對結果", isPresented: $store.uncertain) {
                Button("好", role: .cancel) {}
            } message: {
                Text("未能確認原程式是否收到回覆。")
            }
        }
    }

    private func row(_ entry: ReminderEntry) -> some View {
        let task = entry.task
        let approval = entry.action == "decline"
        let done = task.kind == "done"
        return Section {
            HStack {
                if let icon = icons[task.provider] {
                    ProviderIcon(image: icon, size: 28)
                } else {
                    Image(systemName: done ? "checkmark.circle.fill" : approval ? "lock.shield" : "bubble.left")
                        .foregroundStyle(done ? Color.green : approval ? .orange : .accentColor)
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(task.providerTitle.isEmpty ? task.provider : task.providerTitle).font(.headline)
                    if !task.session.isEmpty { Text(task.session).font(.caption).foregroundStyle(.secondary) }
                }
                Spacer()
                Text(done ? "已完成" : approval ? "權限請求" : entry.action == "submit" ? "等待回覆" : "需查看")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            if entry.action == "submit" {
                if task.questions.count > 1 {
                    ProgressView(value: Double(entry.answered), total: Double(task.questions.count)) {
                        Text("已答 \(entry.answered) / \(task.questions.count)").font(.footnote)
                    }
                }
                ForEach(task.questions.indices, id: \.self) { i in
                    question(entry, i).disabled(entry.waitingUntil != nil)
                }
            } else {
                if !task.detail.isEmpty { Text(task.detail).textSelection(.enabled) }
                if approval { Text("如需允許，請回到 Mac 原程式確認。").foregroundStyle(.secondary) }
                else if !done { Text("請在 Mac 上查看。").foregroundStyle(.secondary) }
            }
            if entry.waitingUntil != nil {
                HStack {
                    ProgressView().controlSize(.small)
                    Text("等待 Mac 確認…").accessibilityIdentifier("waiting-for-mac")
                }
            } else {
                if entry.action == "dismiss" {
                    Button("移除提醒") { Task { await store.respond(to: task) } }
                        .disabled(!store.canSend(entry))
                } else {
                    Button {
                        Task { await store.respond(to: task) }
                    } label: {
                        Text(approval ? "拒絕本次操作" : "送出回答").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .tint(approval ? .red : .accentColor)
                    .disabled(!store.canSend(entry))
                    .accessibilityIdentifier(approval ? "decline-request" : "submit-answer")
                }
            }
        } footer: {
            if !store.online { Text("Mac 離線，暫時無法送出。") }
            else if store.blocked(entry) { Text("請解鎖 Mac 再送出。") }
            else if let note = entry.validationError ?? entry.warning { Text(note).foregroundStyle(.orange) }
        }
    }

    private func question(_ entry: ReminderEntry, _ i: Int) -> some View {
        let task = entry.task
        let q = task.questions[i]
        let multiple = q.mode == "multiple"
        let answer = entry.answers[i]
        return VStack(alignment: .leading, spacing: 10) {
            if !q.header.isEmpty { Text(q.header).font(.subheadline).foregroundStyle(.secondary) }
            Text(q.question).font(.headline)
            if multiple { Text("可選多項").font(.caption).foregroundStyle(.secondary) }
            ForEach(q.options.indices, id: \.self) { j in
                let option = q.options[j]
                let selected = answer.selected.contains(j)
                Button {
                    store.edit(task, question: i, option: j)
                } label: {
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: multiple ? (selected ? "checkmark.square.fill" : "square")
                                                  : (selected ? "checkmark.circle.fill" : "circle"))
                            .foregroundStyle(selected ? Color.accentColor : .secondary)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(option.label)
                            if option.recommended { Text("推薦").font(.caption.bold()).foregroundStyle(.green) }
                            if !option.description.isEmpty {
                                Text(option.description).font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .background(selected ? Color.accentColor.opacity(0.12) : Color.secondary.opacity(0.08),
                                in: RoundedRectangle(cornerRadius: 12))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("answer-option-\(i)-\(j)")
            }
            if q.allowOther {
                TextField(q.options.isEmpty ? "輸入回答" : "其他回答", text: Binding(
                    get: { store.entries.first { $0.task == task }?.answers[i].other ?? "" },
                    set: { store.edit(task, question: i, text: $0) }), axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .lineLimit(1...6)
                    .accessibilityIdentifier("answer-text-\(i)")
            }
        }
        .padding(.vertical, 4)
    }
}
