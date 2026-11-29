import SwiftUI

struct ConnectionSetupSheet: View {
    @EnvironmentObject private var store: ConnectionStore
    @Environment(\.dismiss) private var dismiss

    @State private var draftURL: String = ""
    @State private var showScanner = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("https://example.com:12345/", text: $draftURL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.go)
                        .onSubmit(connectNow)

                    Button {
                        showScanner = true
                    } label: {
                        Label("扫描电脑端二维码", systemImage: "qrcode.viewfinder")
                    }
                } header: {
                    Text("远程入口地址")
                } footer: {
                    Text("输入或扫描电脑「远程」面板中的 HTTPS 隧道或局域网地址。登录后 Cookie 自动保存在本机。")
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .foregroundStyle(.red)
                            .font(.footnote)
                    }
                }

                if !store.recentURLs.isEmpty {
                    Section("最近使用") {
                        ForEach(store.recentURLs, id: \.self) { url in
                            Button {
                                draftURL = url
                                connectNow()
                            } label: {
                                HStack {
                                    Text(url)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    Spacer()
                                    if url == store.serverURLString {
                                        Image(systemName: "checkmark")
                                            .foregroundStyle(.tint)
                                    }
                                }
                            }
                            .foregroundStyle(.primary)
                        }
                    }
                }

                Section {
                    Button(action: connectNow) {
                        HStack {
                            Spacer()
                            Text("连接 DeepSeek Harness")
                                .fontWeight(.semibold)
                            Spacer()
                        }
                    }
                    .disabled(draftURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .navigationTitle("连接配置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if store.pendingLoadURL != nil {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { dismiss() }
                    }
                }
            }
            .onAppear {
                if draftURL.isEmpty {
                    draftURL = store.serverURLString
                }
            }
            .fullScreenCover(isPresented: $showScanner) {
                QRScannerView(
                    onScan: { code in
                        showScanner = false
                        draftURL = code
                        connectNow()
                    },
                    onCancel: {
                        showScanner = false
                    }
                )
                .ignoresSafeArea()
            }
        }
    }

    private func connectNow() {
        if store.connect(to: draftURL) {
            errorMessage = nil
            dismiss()
        } else {
            errorMessage = store.lastError
        }
    }
}
