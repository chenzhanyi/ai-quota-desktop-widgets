import SwiftUI
#if os(iOS)
import AVFoundation
import Vision
import VisionKit
#endif

@MainActor
struct PairingView: View {
    @ObservedObject var hub: PhoneHub
    @State private var input = ""
    @State private var relay = ""
    @State private var name = "iPhone"
    @State private var review: PhoneInvite?
    @State private var scanning = false
    @State private var pairing = false
    @State private var error: String?
    @FocusState private var editing: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(spacing: 12) {
                        Image(systemName: review == nil ? "laptopcomputer.and.iphone" : "lock.shield")
                            .font(.system(size: 58, weight: .medium))
                            .foregroundStyle(.blue)
                            .accessibilityHidden(true)
                        Text(review == nil ? "連接你的 Mac" : "核對配對資料")
                            .font(.title.bold()).accessibilityAddTraits(.isHeader)
                        Text(review == nil ? "在 Mac「AI 額度」偏好設定中開啟「任務膠囊」，從「手機遠端膠囊」產生配對碼。"
                                           : "請確認網址與配對碼和 Mac 顯示的一致。配對後，這部 iPhone 可以讀取對話並接收提醒。")
                            .multilineTextAlignment(.center).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 8)
                    .listRowBackground(Color.clear)
                }
                if let review {
                    Section {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("中繼網址").font(.caption).foregroundStyle(.secondary)
                            Text(review.relay).fixedSize(horizontal: false, vertical: true)
                        }
                        LabeledContent("配對碼") {
                            Text(review.code).font(.title3.monospaced().bold()).foregroundStyle(.blue)
                        }
                    }
                    Section("裝置名稱") {
                        TextField("iPhone", text: $name).focused($editing)
                            .onChange(of: name) { _, value in
                                if value.count > 64 { name = String(value.prefix(64)) }
                            }
                            .accessibilityIdentifier("invite-name")
                    }
                    Button("重新輸入") { fill(input) }
                } else {
                    #if os(iOS)
                    if DataScannerViewController.isSupported {
                        Button {
                            editing = false
                            Task {
                                if await AVCaptureDevice.requestAccess(for: .video), DataScannerViewController.isAvailable {
                                    scanning = true
                                } else {
                                    error = "無法使用相機。請在「設定」允許相機存取，或改用手動配對。"
                                }
                            }
                        } label: {
                            Label("掃描 Mac 的 QR Code", systemImage: "qrcode.viewfinder")
                                .font(.headline).frame(maxWidth: .infinity, minHeight: 32)
                        }
                    }
                    #endif
                    Section {
                        TextField("貼上配對連結或輸入 8 碼", text: $input)
                            .accessibilityIdentifier("invite-input")
                        if !input.contains("://") {
                            TextField("中繼網址（https://…）", text: $relay)
                                .accessibilityIdentifier("invite-relay")
                        }
                    } header: {
                        Text("手動配對")
                    } footer: {
                        Text("配對碼在 2 分鐘內有效。貼上完整連結會自動帶入中繼網址。")
                    }
                    .focused($editing)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                    #endif
                }
                if let error { Text(error).foregroundStyle(.red) }
            }
            .disabled(pairing)
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom) {
                Button(action: proceed) {
                    Group {
                        if pairing { ProgressView().tint(.white) }
                        else { Text(review == nil ? "繼續" : "確認配對").font(.headline) }
                    }
                    .frame(maxWidth: .infinity, minHeight: 28)
                }
                .buttonStyle(.borderedProminent).controlSize(.large)
                .disabled(pairing || (review == nil ? input : name).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityIdentifier(review == nil ? "invite-next" : "invite-confirm")
                .padding().background(.bar)
            }
            .tint(.blue)
            .onChange(of: hub.invitation, initial: true) { _, value in
                guard !value.isEmpty, !pairing else { return }
                fill(value)
                hub.invitation = ""
            }
            #if os(iOS)
            .sheet(isPresented: $scanning) {
                NavigationStack {
                    QRReader { code in
                        if let code { fill(code) }
                        else {
                            scanning = false
                            error = "相機暫時無法使用，請改用手動配對。"
                        }
                    }
                    .navigationTitle("掃描配對 QR Code")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("取消") { scanning = false }
                        }
                    }
                }
            }
            #endif
        }
    }

    private func fill(_ value: String) {
        editing = false
        scanning = false
        review = nil
        input = value
        error = nil
    }

    private func proceed() {
        editing = false
        error = nil
        guard let invite = review else {
            do { review = try PhoneInvite.parse(input, relay: relay) }
            catch { self.error = error.localizedDescription }
            return
        }
        guard !pairing else { return }
        pairing = true
        Task {
            defer { pairing = false }
            do { try await hub.link.pair(invite: invite, name: name) }
            catch let failure as LinkError { error = failure.localizedDescription }
            catch { self.error = "無法連線，請核對中繼網址和網路連線。" }
        }
    }
}

#if os(iOS)
private struct QRReader: UIViewControllerRepresentable {
    let finish: (String?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(finish) }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])],
                                                recognizesMultipleItems: false, isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        do { try scanner.startScanning() }
        catch { Task { finish(nil) } }
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {}

    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) {
        scanner.delegate = nil
        scanner.stopScanning()
    }

    @MainActor
    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        private var finish: ((String?) -> Void)?
        init(_ finish: @escaping (String?) -> Void) { self.finish = finish }

        func dataScanner(_ scanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            for case .barcode(let barcode) in addedItems {
                guard let text = barcode.payloadStringValue else { continue }
                finish?(text)
                finish = nil
                scanner.stopScanning()
                return
            }
        }

        func dataScanner(_ scanner: DataScannerViewController, becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable) {
            finish?(nil)
            finish = nil
        }
    }
}
#endif
