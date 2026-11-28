import SwiftUI
import VCCore
import VCSkill

/// 会話の面の上に、固定で出す帯（SPEC F83）：**いまの話題**と、要点。開くと、ここまでの流れ（話題の移り変わり）。スクロールしても、残る。
/// 更新中は、前の内容を残して、小さく「更新中」。失敗しても、前の内容のまま、小さく知らせる。
struct LiveBanner: View {
    @ObservedObject var live: LiveDigestController
    @ObservedObject var session: TranscriptSession
    @ObservedObject var panel: TranscriptPanelState

    var body: some View {
        if let current = live.state.current {
            digest(current)
        } else if session.isActive {
            waiting
        }
    }

    /// まだ、何もない：発話がたまると、出る。
    private var waiting: some View {
        HStack(spacing: 8) {
            Image(systemName: "text.badge.star").vcFont(12, weight: .semibold).foregroundStyle(TranscriptPalette.teal.opacity(0.7))
            Text(tr("話を聞いています。発話がたまると、ここに「いまの話」が出ます。")).vcFont(11.5).foregroundStyle(.white.opacity(0.55)).lineLimit(2)
        }
        .padding(.horizontal, 12).padding(.vertical, 9).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.18), style: StrokeStyle(lineWidth: 0.8, dash: [4, 3])))
        .padding(.horizontal, 16).padding(.top, 10)
    }

    private func digest(_ current: LiveDigest) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(tr("いまの話")).vcFont(10.5, weight: .semibold).foregroundStyle(TranscriptPalette.teal)
                Spacer(minLength: 6)
                statusLabel(updatedAt: current.updatedAt)
            }
            Text(current.topic).vcFont(14, weight: .bold).foregroundStyle(.white).lineLimit(1)
            if panel.flowOpen {
                ForEach(Array(current.points.enumerated()), id: \.offset) { _, point in
                    Text("• " + point).vcFont(12).foregroundStyle(.white.opacity(0.82)).fixedSize(horizontal: false, vertical: true)
                }
                flow(current)
            } else if !current.points.isEmpty {
                Text(current.points.prefix(2).joined(separator: " ・ "))   // l10n-skip：点をつなぐ区切り.vcFont(12).foregroundStyle(.white.opacity(0.75)).lineLimit(2)
            }
            Button { withAnimation(.easeOut(duration: 0.18)) { panel.flowOpen.toggle() } } label: {
                Label(panel.flowOpen ? tr("閉じる") : tr("ここまでの流れ"), systemImage: panel.flowOpen ? "chevron.up" : "chevron.down").vcFont(10.5, weight: .medium).foregroundStyle(TranscriptPalette.teal)
            }
            .buttonStyle(.plain).padding(.top, 2)
        }
        .padding(.horizontal, 13).padding(.vertical, 9).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(LinearGradient(colors: [TranscriptPalette.teal.opacity(0.17), TranscriptPalette.teal.opacity(0.07)], startPoint: .top, endPoint: .bottom)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(TranscriptPalette.teal.opacity(0.35), lineWidth: 0.8))
        .padding(.horizontal, 16).padding(.top, 10)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func statusLabel(updatedAt: Date) -> some View {
        switch live.status {
        case .updating:
            HStack(spacing: 4) { ProgressView().controlSize(.mini); Text(tr("更新中…")).vcFont(10) }.foregroundStyle(.white.opacity(0.5))
        case let .failed(why):
            Label(tr("更新できませんでした"), systemImage: "exclamationmark.triangle.fill").vcFont(10).foregroundStyle(TranscriptPalette.orange).help(why)
        case .idle:
            Text(tr("\(updatedAt.formatted(.dateTime.hour().minute())) 更新")).vcFont(10).foregroundStyle(.white.opacity(0.4))
        }
    }

    /// ここまでの流れ：終わった区間と、いまの話題（時刻つき）。
    private func flow(_ current: LiveDigest) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Rectangle().fill(.white.opacity(0.12)).frame(height: 0.7).padding(.vertical, 3)
            ForEach(live.state.flow) { item in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(item.from.formatted(.dateTime.hour().minute())).vcFont(11, weight: .semibold).monospacedDigit().foregroundStyle(TranscriptPalette.teal).frame(width: 40, alignment: .leading)
                    Text(item.topic + (item.id == current.id ? "　" + tr("← いま") : "")).vcFont(11.5).foregroundStyle(.white.opacity(item.id == current.id ? 0.95 : 0.7)).lineLimit(2)
                }
            }
            Text(tr("全体の要約は、「要約」の面で作れます。")).vcFont(10).foregroundStyle(.white.opacity(0.4)).padding(.top, 2)
        }
    }
}

/// 会話のリストの途中に入る、**終わった区間の要約**のカード（F83）。その区間の吹き出しを、畳める。消せる。
struct SectionCard: View {
    let digest: LiveDigest
    let count: Int
    let folded: Bool
    let toggleFold: () -> Void
    let delete: () -> Void
    @StateObject private var hover = HoverState()

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            UnevenRoundedRectangle(topLeadingRadius: 4, bottomLeadingRadius: 4).fill(TranscriptPalette.teal.opacity(0.8)).frame(width: 3)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(tr("区間の要約")).vcFont(10.5, weight: .semibold).foregroundStyle(TranscriptPalette.teal)
                    Spacer(minLength: 6)
                    Text(digest.from.formatted(.dateTime.hour().minute()) + "–" + digest.to.formatted(.dateTime.hour().minute())).vcFont(10).monospacedDigit().foregroundStyle(.white.opacity(0.4))
                    Button(action: delete) { Image(systemName: "trash").vcFont(10.5) }.buttonStyle(.plain).foregroundStyle(.white.opacity(0.55)).opacity(hover.on ? 1 : 0).help(tr("この要約を消す（発話は、残ります）")).accessibilityLabel(tr("この要約を消す"))
                }
                Text(digest.topic).vcFont(13, weight: .bold).foregroundStyle(.white)
                ForEach(Array(digest.points.enumerated()), id: \.offset) { _, point in
                    Text("• " + point).vcFont(11.5).foregroundStyle(.white.opacity(0.8)).fixedSize(horizontal: false, vertical: true)
                }
                Button(action: toggleFold) {
                    Label(folded ? tr("発話 \(count) 件を開く") : tr("発話 \(count) 件を畳む"), systemImage: folded ? "chevron.right" : "chevron.down").vcFont(10.5, weight: .medium).foregroundStyle(TranscriptPalette.teal)
                }
                .buttonStyle(.plain).padding(.top, 2)
            }
            .padding(.horizontal, 11).padding(.vertical, 8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(UnevenRoundedRectangle(bottomTrailingRadius: 12, topTrailingRadius: 12).fill(TranscriptPalette.teal.opacity(0.10)))
        .onHover { hover.on = $0 }
        .padding(.vertical, 6)
    }
}
