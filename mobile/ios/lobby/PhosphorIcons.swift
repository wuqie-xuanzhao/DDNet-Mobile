import SwiftUI

// 由 @phosphor-icons/core 2.1.1 (MIT) 的 SVG 子集提供（bold，选中态 fill）；图标位于 Assets.xcassets。
enum PhosphorIcon: String {
    case arrowLeft = "ph_arrow_left"
    case arrowsClockwise = "ph_arrows_clockwise"
    case arrowsDownUp = "ph_arrows_down_up"
    case caretDown = "ph_caret_down"
    case caretLeft = "ph_caret_left"
    case caretRight = "ph_caret_right"
    case caretUp = "ph_caret_up"
    case check = "ph_check"
    case checkCircle = "ph_check_circle"
    case x = "ph_x"
    case xCircle = "ph_x_circle"
    case plus = "ph_plus"
    case trash = "ph_trash"
    case magnifyingGlass = "ph_magnifying_glass"
    case user = "ph_user"
    case users = "ph_users"
    case userCircle = "ph_user_circle"
    case userCircleCheck = "ph_user_circle_check"
    case play = "ph_play"
    case playCircle = "ph_play_circle"
    case gearSix = "ph_gear_six"
    case wrench = "ph_wrench"
    case paintBrush = "ph_paint_brush"
    case bell = "ph_bell"
    case info = "ph_info"
    case warning = "ph_warning"
    case warningCircle = "ph_warning_circle"
    case lock = "ph_lock"
    case pencilSimple = "ph_pencil_simple"
    case smiley = "ph_smiley"
    case image = "ph_image"
    case palette = "ph_palette"
    case translate = "ph_translate"
    case listBullets = "ph_list_bullets"
    case hardDrives = "ph_hard_drives"
    case export = "ph_export"
    case downloadSimple = "ph_download_simple"
    case copy = "ph_copy"
    case moon = "ph_moon"
    case eye = "ph_eye"
    case dotsThreeVertical = "ph_dots_three_vertical"
    case dotsThreeCircle = "ph_dots_three_circle"
    case slidersHorizontal = "ph_sliders_horizontal"
    case filmStrip = "ph_film_strip"
    case paperPlaneRight = "ph_paper_plane_right"
    case pushPin = "ph_push_pin"
    case pushPinSlash = "ph_push_pin_slash"
    case star = "ph_star"
    case circle = "ph_circle"
    case monitor = "ph_monitor"
    case speakerHigh = "ph_speaker_high"
    case playFill = "ph_play_fill"
    case starFill = "ph_star_fill"
    case pushPinFill = "ph_push_pin_fill"
    case checkCircleFill = "ph_check_circle_fill"
    case xCircleFill = "ph_x_circle_fill"
    case wifiSlash = "ph_wifi_slash"
}

struct PhIcon: View {
    let assetName: String
    let size: CGFloat

    init(_ icon: PhosphorIcon, size: CGFloat = 20) {
        self.assetName = icon.rawValue
        self.size = size
    }

    var body: some View {
        Image(assetName)
            .renderingMode(.template)
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
    }
}

struct PhEmptyState: View {
    let title: String
    let icon: PhosphorIcon
    var message: String? = nil
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 10) {
            PhIcon(icon, size: 44)
                .foregroundStyle(.secondary)
            Text(title)
                .font(.headline)
                .foregroundStyle(.secondary)
            if let message {
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.bordered)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension Label where Title == Text, Icon == PhIcon {
    init(_ title: String, icon: PhosphorIcon, size: CGFloat = 18) {
        self.init { Text(title) } icon: { PhIcon(icon, size: size) }
    }
}

extension Button where Label == SwiftUI.Label<Text, PhIcon> {
    init(_ title: String, icon: PhosphorIcon, size: CGFloat = 18, action: @escaping () -> Void) {
        self.init(action: action) { Label(title, icon: icon, size: size) }
    }
}
