import SwiftUI
import UIKit

@_cdecl("DDNetShowSpectatorOverlay")
func ddnetShowSpectatorOverlay() {
    if Thread.isMainThread {
        MainActor.assumeIsolated { SpectatorOverlayPresenter.shared.show() }
    } else {
        DispatchQueue.main.async { SpectatorOverlayPresenter.shared.show() }
    }
}

@_cdecl("DDNetHideSpectatorOverlay")
func ddnetHideSpectatorOverlay() {
    if Thread.isMainThread {
        MainActor.assumeIsolated { SpectatorOverlayPresenter.shared.hide() }
    } else {
        DispatchQueue.main.async { SpectatorOverlayPresenter.shared.hide() }
    }
}

@MainActor
final class SpectatorOverlayPresenter {
    static let shared = SpectatorOverlayPresenter()

    private weak var presented: UIViewController?

    func show(attempt: Int = 0) {
        guard presented == nil else { return }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first else {
            return
        }
        guard let window = scene.windows.first(where: { $0.isKeyWindow }) ?? scene.windows.first,
              let root = window.rootViewController,
              root.view.window != nil,
              root.presentedViewController == nil else {
            if attempt < 30 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { self.show(attempt: attempt + 1) }
            }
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

    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State private var settingsOpen = false
    @State private var rconOpen = false
    @State private var workshopOpen = false
    @State private var hideHud = false
    @State private var vsync = false
    @State private var quickFps = false
    @State private var quickMute = false
    @State private var quickChat = true
    @State private var quickZen = false
    @State private var quickCrosshair = true
    @State private var quickScoreHud = false
    @State private var panelOpacity = 70

    private let serverAddress: String
    private let serverInfo: String

    private var sharedLiveModel: RconModel? {
        guard let model = LiveRconShare.shared.model, model.authenticated,
              RconModel.normalize(model.address) == RconModel.normalize(serverAddress) else { return nil }
        return model
    }

    init(close: @escaping () -> Void) {
        self.close = close
        // 一次锁取全：地址、服务器信息、HUD 显隐、垂直同步。
        var addressBuffer = [CChar](repeating: 0, count: 256)
        var infoBuffer = [CChar](repeating: 0, count: 4096)
        var hideHudValue: Int32 = 0
        var vsyncValue: Int32 = 0
        addressBuffer.withUnsafeMutableBufferPointer { addressPtr in
            infoBuffer.withUnsafeMutableBufferPointer { infoPtr in
                _ = DDNetIosMenuSnapshot(addressPtr.baseAddress, 256, &hideHudValue, &vsyncValue, infoPtr.baseAddress, 4096)
            }
        }
        serverAddress = String(cString: addressBuffer)
        serverInfo = String(cString: infoBuffer)
        _hideHud = State(initialValue: hideHudValue != 0)
        _vsync = State(initialValue: vsyncValue != 0)
        let quick = DDNetIosQuickSettingsSnapshot()
        _quickFps = State(initialValue: quick & 1 != 0)
        _quickMute = State(initialValue: quick & 2 != 0)
        _quickChat = State(initialValue: quick & 4 != 0)
        _quickZen = State(initialValue: quick & 8 != 0)
        _quickCrosshair = State(initialValue: quick & 64 != 0)
        _quickScoreHud = State(initialValue: quick & 128 != 0)
        _panelOpacity = State(initialValue: Int(DDNetIosPanelOpacity()))
        let screen = ProcessInfo.processInfo.environment["QM_TEST_SCREEN"]
        _settingsOpen = State(initialValue: screen == "settings")
        _rconOpen = State(initialValue: screen == "rcon")
    }

    var body: some View {
        ZStack {
            Color.black.opacity(0.35).ignoresSafeArea()
            if #available(iOS 26.0, *) {
                GlassEffectContainer(spacing: 14) { card }
            } else {
                card
            }
        }
        .preferredColorScheme(.dark)
        .sheet(isPresented: $settingsOpen) { settings }
        .sheet(isPresented: $rconOpen) {
            RconView(initialAddress: serverAddress, sharedModel: sharedLiveModel) { rconOpen = false }
        }
        .sheet(isPresented: $workshopOpen) {
            NavigationStack { LobbyWorkshop(liveSession: true) }
        }
    }

    private var card: some View {
        Group {
            if verticalSizeClass == .compact {
                HStack(alignment: .top, spacing: 18) {
                    VStack(alignment: .leading, spacing: 12) {
                        titleBlock
                        disconnectButton
                    }
                    .frame(width: 250)
                    primaryButtons
                }
            } else {
                VStack(spacing: 10) {
                    titleBlock
                    primaryButtons
                    disconnectButton
                }
            }
        }
        .padding(22)
        .frame(maxWidth: 620)
        .qmGlassCard(cornerRadius: 30)
        .padding(24)
    }

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("观战菜单")
                .font(.title2.weight(.semibold))
            Text("关闭浮层后继续观战。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var primaryButtons: some View {
        VStack(spacing: 10) {
            menuButton("继续观战", filled: true) { close() }
            menuButton("远程控制台", enabled: !serverAddress.isEmpty,
                       supporting: serverAddress.isEmpty ? "回放或离线时没有可用的服务器地址" : serverAddress) {
                rconOpen = true
            }
            menuButton("资源与工坊") { workshopOpen = true }
            menuButton("观战设置") { settingsOpen = true }
            if !serverInfo.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("服务器信息")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(serverInfo)
                        .font(.footnote)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(12)
                .qmGlassCard(cornerRadius: 18)
            }
        }
    }

    private var disconnectButton: some View {
        menuButton("断开连接 / 退出", destructive: true) {
            DDNetIosMenuAction(lobbyMenuActionDisconnect)
            close()
        }
    }

    private var settings: some View {
        NavigationStack {
            Form {
                Section("观战设置") {
                    Toggle("隐藏触控 HUD", isOn: $hideHud)
                        .onChange(of: hideHud) { _, _ in DDNetIosMenuAction(3) }
                    Toggle("垂直同步", isOn: $vsync)
                        .onChange(of: vsync) { _, _ in DDNetIosMenuAction(4) }
                    HStack {
                        Text("面板不透明度")
                        Slider(value: Binding(
                            get: { Double(panelOpacity) },
                            set: { value in
                                let rounded = Int(value.rounded())
                                if rounded != panelOpacity {
                                    panelOpacity = rounded
                                    DDNetIosSetPanelOpacity(Int32(rounded))
                                }
                            }
                        ), in: 30...100, step: 1)
                        Text("\(panelOpacity)%")
                            .frame(width: 40, alignment: .trailing)
                            .foregroundStyle(.secondary)
                    }
                }
                Section("快捷设置") {
                    Toggle("显示 FPS", isOn: $quickFps)
                        .onChange(of: quickFps) { _, value in DDNetIosSetQuickSetting(1, value ? 1 : 0) }
                    Toggle("静音", isOn: $quickMute)
                        .onChange(of: quickMute) { _, value in DDNetIosSetQuickSetting(2, value ? 1 : 0) }
                    Toggle("聊天框", isOn: $quickChat)
                        .onChange(of: quickChat) { _, value in DDNetIosSetQuickSetting(4, value ? 1 : 0) }
                    Toggle("禅模式", isOn: $quickZen)
                        .onChange(of: quickZen) { _, value in DDNetIosSetQuickSetting(8, value ? 1 : 0) }
                    Toggle("显示分数 HUD", isOn: Binding(
                        get: { quickScoreHud && !quickZen },
                        set: { value in
                            quickScoreHud = value
                            DDNetIosSetQuickSetting(128, value ? 1 : 0)
                        }
                    ))
                    .disabled(quickZen)
                    Toggle("中央准星", isOn: $quickCrosshair)
                        .onChange(of: quickCrosshair) { _, value in DDNetIosSetQuickSetting(64, value ? 1 : 0) }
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
