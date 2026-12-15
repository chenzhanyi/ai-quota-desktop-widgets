import SwiftUI

struct QuotaView: View {
    @ObservedObject var hub: PhoneHub

    var body: some View {
        NavigationStack {
            Group {
                if let snapshot = hub.quota {
                    List {
                        Section {
                            ForEach(snapshot.cards, id: \.id) { card in
                                QuotaCardView(card: card)
                            }
                        } header: {
                            HStack {
                                Text(hub.status == .online ? "上次同步" : "離線・上次同步")
                                Text(Date(timeIntervalSince1970: Double(snapshot.updatedAt)), format: .dateTime.month().day().hour().minute())
                            }.textCase(nil)
                        }
                    }.refreshable { await hub.sync() }
                } else {
                    ContentUnavailableView("等待 Mac 同步", systemImage: "chart.bar",
                        description: Text("請確認 Mac 已連線，並使用支援額度同步的版本。"))
                }
            }
            .navigationTitle("額度")
            .toolbar {
                Button("同步", systemImage: "arrow.clockwise") { Task { await hub.sync() } }
                    .disabled(hub.status != .online)
            }
        }
    }
}

private struct QuotaCardView: View {
    private let card: RemoteQuotaCard

    init(card: RemoteQuotaCard) {
        self.card = card.status.hasPrefix("權限不足")
            ? RemoteQuotaCard(id: card.id, title: card.title, status: card.status)
            : card
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(card.title).font(.headline)
                if !card.badge.isEmpty && !card.rows.isEmpty {
                    Text(card.badge).font(.caption.weight(.medium)).foregroundStyle(.tint)
                }
                Spacer()
                if let stamp = card.updatedAt, !card.rows.isEmpty {
                    Text(Date(timeIntervalSince1970: Double(stamp)), style: .time)
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if !card.status.isEmpty {
                Text(card.status).font(.subheadline).foregroundStyle(.secondary)
                    .accessibilityIdentifier("quota-status-" + card.id)
            }
            ForEach(card.rows.indices, id: \.self) { index in
                let row = card.rows[index]
                VStack(alignment: .leading, spacing: 5) {
                    LabeledContent {
                        Text(row.value).monospacedDigit().fontWeight(.semibold)
                            .foregroundStyle(.primary)
                            .accessibilityIdentifier("quota-" + card.id + "-\(index)")
                    } label: { Text(row.label) }
                    if let percent = row.percent {
                        ProgressView(value: min(100, max(0, percent)), total: 100)
                    }
                    if !row.detail.isEmpty { Text(row.detail).font(.caption).foregroundStyle(.secondary) }
                }
            }
            if !card.footnote.isEmpty { Text(card.footnote).font(.caption).foregroundStyle(.secondary) }
        }
        .padding(.vertical, 8)
    }
}
