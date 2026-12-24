
import SwiftUI

struct PaywallView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var model: AppModel
    @ObservedObject var purchases: Purchases

    private var price: String? {
        if let price = purchases.pro?.displayPrice { return price }
        return Launch.isolated ? L.t("$3.99") : nil
    }

    private let amber = Palette.accent
    private let blue = SnoreTheme.mist.accent
    private let teal = SnoreTheme.tide.accent
    private let coral = Palette.adaptive(light: 0x9C4937, dark: 0xF3AB93)

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    hero
                    VStack(alignment: .leading, spacing: 14) {
                        perk("archivebox.fill", amber, "不限录制与完整历史", "想记多少晚就记多少晚，随时翻回旧记录。")
                        perk("waveform", blue, "整晚回放和梦话片段", "定位夜里的声音，快速听到想找的那一段。")
                        perk("chart.xyaxis.line", teal, "鼾声趋势与因素对比", "对比每晚的变化，看看不同习惯下的分数。")
                        perk("square.and.arrow.up", coral, "导出与分享报告", "把录音和记录存成文件，把单晚结果做成分享卡。")
                        perk("square.grid.2x2", blue, "更多小组件", "在主屏幕和锁屏上快速查看鼾声分数。")
                        perk("bell.badge.fill", amber, "多次睡前提醒", "按自己的作息安排睡前提醒。")
                        perk("paintpalette.fill", teal, "主题配色", "换上自己喜欢的夜间配色。")
                        perk("person.2.fill", coral, "多人记录", "为每个人分开保存记录，趋势互不混杂。")
                    }
                    .nightCard()
                    comparison
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
            }
            .background(Palette.background.ignoresSafeArea())
            .safeAreaInset(edge: .bottom, spacing: 0) { footer }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.subheadline.bold())
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel(L.t("关闭"))
                    .accessibilityIdentifier("closePaywall")
                }
            }
        }
        .task { await purchases.loadProducts() }
        .onChange(of: model.data.entitlement.purchasedPro) { _, purchased in
            if purchased { dismiss() }
        }
    }

    private var hero: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Image(systemName: "moon.stars.fill")
                Image(systemName: "waveform")
            }
            .font(.system(size: 28, weight: .medium))
            .foregroundStyle(Palette.moon)
            .accessibilityHidden(true)
            Text(L.t("解锁高级版"))
                .font(.largeTitle.bold())
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("paywallPage")
            Text(L.t("把每晚的鼾声记录，变成看得见的变化。"))
                .font(.subheadline)
                .foregroundStyle(Palette.pale)
            if !model.data.entitlement.purchasedPro && model.hasPro && model.remainingDays > 0 {
                Text(L.f("高级功能还剩 %@ 天", String(model.remainingDays)))
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Palette.moon)
            }
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(20)
        .background(Palette.premiumGradient, in: RoundedRectangle(cornerRadius: 20))
        .shadow(color: .black.opacity(0.08), radius: 12, y: 4)
    }

    private func perk(_ icon: String, _ color: Color, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            PremiumIcon(symbol: icon, color: color)
            VStack(alignment: .leading, spacing: 3) {
                Text(L.t(title)).font(.subheadline.weight(.semibold)).foregroundStyle(Palette.ink)
                Text(L.t(detail)).font(.footnote).foregroundStyle(Palette.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var comparison: some View {
        VStack(alignment: .leading, spacing: 9) {
            comparisonRow("功能", "免费版", "高级版", header: true)
            Divider()
            comparisonRow("录制额度", "最多 5 晚", "不限")
            comparisonRow("历史记录", "近期记录", "完整历史")
            comparisonRow("小组件", "默认小组件", "全部尺寸与锁屏")
            comparisonRow("睡前提醒", "每天一次", "每天多次")
        }
        .nightCard()
    }

    private func comparisonRow(_ feature: String, _ free: String, _ premium: String, header: Bool = false) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text(L.t(feature)).foregroundStyle(Palette.ink).frame(maxWidth: .infinity, alignment: .leading)
            Text(L.t(free)).foregroundStyle(Palette.secondary).frame(maxWidth: .infinity, alignment: .leading)
            Text(L.t(premium)).foregroundStyle(amber).frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(header ? .footnote.bold() : .footnote)
        .accessibilityElement(children: .combine)
    }

    private var footer: some View {
        VStack(spacing: 5) {
            if model.data.entitlement.purchasedPro {
                Label(L.t("已买断"), systemImage: "checkmark.circle.fill").foregroundStyle(amber)
            } else {
                Button {
                    Task { await purchases.buyPro() }
                } label: {
                    VStack(spacing: 3) {
                        Label(price.map { L.f("一次买断 %@", $0) } ?? L.t("查看买断价格"), systemImage: "lock.open.fill")
                            .font(.headline)
                        Text(L.t("一次买断 · 永久使用")).font(.caption.weight(.medium))
                    }
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 8)
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .foregroundStyle(Palette.onAccent)
                    .background(Palette.accent, in: RoundedRectangle(cornerRadius: 14))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(purchases.busy)
                .accessibilityIdentifier("proPurchase")
            }
            Text(L.t("无订阅、无广告")).font(.caption).foregroundStyle(Palette.secondary)
            if purchases.busy { ProgressView() }
            if let message = purchases.message {
                Text(message).font(.caption).foregroundStyle(Palette.secondary)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 18) { footerLinks }
                VStack(spacing: 0) { footerLinks }
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .background(Palette.background)
    }

    @ViewBuilder private var footerLinks: some View {
        if model.firstLaunchOffer && !model.data.entitlement.purchasedPro {
            Button {
                dismiss()
            } label: {
                Text(L.t("继续用免费版")).font(.subheadline.weight(.semibold))
                    .frame(minHeight: 44).contentShape(Rectangle())
            }
            .accessibilityIdentifier("continueFree")
        }
        Button {
            Task { await purchases.restore() }
        } label: {
            Text(L.t("恢复购买")).font(.subheadline)
                .frame(minHeight: 44).contentShape(Rectangle())
        }
        .accessibilityIdentifier("restorePurchases")
        .disabled(purchases.busy)
    }
}
