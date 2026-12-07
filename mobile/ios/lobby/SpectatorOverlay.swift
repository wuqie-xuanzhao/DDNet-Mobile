import SwiftUI
import UIKit

@_cdecl("DDNetShowSpectatorOverlay")
func ddnetShowSpectatorOverlay() {
    DispatchQueue.main.async {
        SpectatorOverlayPresenter.shared.show()
    }
}

@_cdecl("DDNetHideSpectatorOverlay")
func ddnetHideSpectatorOverlay() {
    DispatchQueue.main.async {
        SpectatorOverlayPresenter.shared.hide()
    }
}

@MainActor
final class SpectatorOverlayPresenter {
    static let shared = SpectatorOverlayPresenter()

    private weak var presented: UIViewController?

    func show() {
        NSLog("QmOverlay show called")
        guard presented == nil else { return }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first else {
            return
        }
        guard let window = scene.windows.first(where: { $0.isKeyWindow }) ?? scene.windows.first,
              let root = window.rootViewController else {
            return
        }
        let host = UIHostingController(rootView: AnyView(
            SpectatorOverlayView(close: { [weak self] in self?.hide() })
        ))
        host.view.backgroundColor = .clear
        host.overrideUserInterfaceStyle = .dark
        host.modalPresentationStyle = .overFullScreen
        host.modalTransitionStyle = .crossDissolve
        root.present(host, animated: false)
        presented = host
    }

    func hide() {
        presented?.dismiss(animated: false)
        presented = nil
    }
}

private struct SpectatorOverlayView: View {
    let close: () -> Void

    @State private var settingsOpen = false
    @State private var rconOpen = false
    @State private var hideHud = DDNetIosMenuHideHud() != 0
    @State private var vsync = DDNetIosMenuVsync() != 0

    private let serverAddress: String

    init(close: @escaping () -> Void) {
        self.close = close
        if let pointer = DDNetIosMenuServerAddress() {
            serverAddress = String(cString: pointer)
        } else {
            serverAddress = ""
        }
        let screen = ProcessInfo.processInfo.environment["QM_TEST_SCREEN"]
        _settingsOpen = State(initialValue: screen == "settings")
        _rconOpen = State(initialValue: screen == "rcon")
    }

    var body: some View {
        if ProcessInfo.processInfo.environment["QM_OVERLAY_PROBE"] == "1" {
            Color.red.ignoresSafeArea()
        } else {
            ZStack {
                Color.red.ignoresSafeArea()
                if #available(iOS 26.0, *) {
                    GlassEffectContainer(spacing: 14) { card }
                } else {
                    card
                }
            }
            .preferredColorScheme(.dark)
            .sheet(isPresented: $settingsOpen) { settings }
            .sheet(isPresented: $rconOpen) {
                RconView(initialAddress: serverAddress) { rconOpen = false }
            }
        }
    }

    private var card: some View {
        VStack(spacing: 10) {
            Text("观战菜单")
                .font(.title2.weight(.semibold))
                .frame(maxWidth: .infinity, alignment: .leading)
            Text("关闭浮层后继续观战。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            menuButton("继续观战", filled: true) { close() }
            menuButton("F1 控制台") {
                DDNetIosMenuAction(1)
                close()
            }
            menuButton("远程控制台", enabled: !serverAddress.isEmpty,
                       supporting: serverAddress.isEmpty ? "回放或离线时没有可用的服务器地址" : serverAddress) {
                rconOpen = true
            }
            menuButton("观战设置") { settingsOpen = true }
            menuButton("断开连接 / 退出", destructive: true) {
                DDNetIosMenuAction(2)
                close()
            }
        }
        .padding(22)
        .frame(maxWidth: 560)
        .qmGlassCard(cornerRadius: 30)
        .padding(24)
    }

    private var settings: some View {
        NavigationStack {
            Form {
                Section("观战设置") {
                    Toggle("隐藏触控 HUD", isOn: $hideHud)
                        .onChange(of: hideHud) { _, _ in DDNetIosMenuAction(3) }
                    Toggle("垂直同步", isOn: $vsync)
                        .onChange(of: vsync) { _, _ in DDNetIosMenuAction(4) }
                }
                Section {
                    Text("不会打开桌面菜单或编辑器。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("观战设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("关闭") { settingsOpen = false }
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    @ViewBuilder
    private func menuButton(_ title: String, filled: Bool = false, destructive: Bool = false,
                            enabled: Bool = true,
                            supporting: String? = nil, action: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if #available(iOS 26.0, *) {
                if filled {
                    Button(action: action) { label(title, bold: true) }
                        .buttonStyle(.glassProminent)
                        .disabled(!enabled)
                } else if destructive {
                    Button(action: action) { label(title, bold: true) }
                        .buttonStyle(.glassProminent)
                        .tint(Color(red: 0.55, green: 0.2, blue: 0.2))
                        .disabled(!enabled)
                } else {
                    Button(action: action) { label(title, bold: false) }
                        .buttonStyle(.glass)
                        .disabled(!enabled)
                }
            } else if filled || destructive {
                Button(action: action) { label(title, bold: true) }
                    .buttonStyle(.borderedProminent)
                    .tint(destructive ? Color(red: 0.55, green: 0.2, blue: 0.2) : nil)
                    .disabled(!enabled)
            } else {
                Button(action: action) { label(title, bold: false) }
                    .buttonStyle(.bordered)
                    .disabled(!enabled)
            }
            if let supporting {
                Text(supporting)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
            }
        }
    }

    private func label(_ title: String, bold: Bool) -> some View {
        Text(title)
            .fontWeight(bold ? .semibold : .regular)
            .frame(maxWidth: .infinity)
            .frame(height: 48)
    }
}

private extension View {
    @ViewBuilder
    func qmGlassCard(cornerRadius: CGFloat) -> some View {
        if #available(iOS 26.0, *) {
            glassEffect(.regular, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        } else {
            background(.regularMaterial, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        }
    }
}
