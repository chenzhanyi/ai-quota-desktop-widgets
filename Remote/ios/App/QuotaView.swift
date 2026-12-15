import SwiftUI

extension RemoteQuotaSnapshot {
    var redacted: Self {
        // Resolve duplicate IDs before publishing. A denial overrides every reading for that provider.
        var denied: [String: RemoteQuotaCard] = [:]
        for card in cards where card.status.hasPrefix("權限不足") {
            denied[card.id] = RemoteQuotaCard(id: card.id, title: card.title, status: "權限不足，請前往 Mac 取得權限")
        }
        var seen = Set<String>()
        let unique = cards.filter { seen.insert($0.id).inserted }.map { denied[$0.id] ?? $0 }
        return Self(updatedAt: updatedAt, cards: unique)
    }
}

struct QuotaView: View {
    @ObservedObject var hub: PhoneHub

    var body: some View {
        NavigationStack {
            Group {
                if let snapshot = hub.quota {
                    List {
                        Section {
                            ForEach(snapshot.cards, id: \.id) { card in
                                QuotaCardView(card: card, icon: hub.icons[card.id])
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
    let card: RemoteQuotaCard
    let icon: CGImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                if let icon { ProviderIcon(image: icon, size: 26) }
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
