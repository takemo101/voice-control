import SwiftUI
import VCCore
import VCSkill

/// 会話の面の上に、固定で出す帯（SPEC F83）：**いまの話題**と、**ここまでの要点**（途中結果。更新のたびに、上書きされる）。スクロールしても、残る。
/// 閉じているときは、題と要点 2 つまで。開くと、すべて。更新中は、前の内容を残して、小さく「更新中」。失敗しても、前の内容のまま、小さく知らせる。新しく増えた要点は、数秒だけ、目立つ。
struct LiveBanner: View {
    @ObservedObject var live: LiveDigestController
    @ObservedObject var session: TranscriptSession
    @ObservedObject var panel: TranscriptPanelState

    /// 閉じているときに出す、要点の数。
    private static let collapsedPoints = 2

    var body: some View {
        if let digest = live.state.digest {
            card(digest)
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

    private func card(_ digest: LiveDigest) -> some View {
        let shown = panel.digestOpen ? digest.points : Array(digest.points.prefix(Self.collapsedPoints))
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(tr("いまの話")).vcFont(10.5, weight: .semibold).foregroundStyle(TranscriptPalette.teal)
                Spacer(minLength: 6)
                statusLabel(updatedAt: digest.updatedAt)
            }
            Text(digest.topic).vcFont(14, weight: .bold).foregroundStyle(.white).lineLimit(1)
            ForEach(Array(shown.enumerated()), id: \.offset) { _, point in
                let fresh = live.freshPoints.contains(point)
                Text("• " + point).vcFont(12, weight: fresh ? .semibold : .regular).foregroundStyle(fresh ? TranscriptPalette.teal : .white.opacity(0.8)).lineLimit(panel.digestOpen ? nil : 2).fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity)
            }
            if digest.points.count > Self.collapsedPoints {
                Button { withAnimation(.easeOut(duration: 0.18)) { panel.digestOpen.toggle() } } label: {
                    Label(panel.digestOpen ? tr("閉じる") : tr("すべて見る（\(digest.points.count)）"), systemImage: panel.digestOpen ? "chevron.up" : "chevron.down").vcFont(10.5, weight: .medium).foregroundStyle(TranscriptPalette.teal)
                }
                .buttonStyle(.plain).padding(.top, 2)
            }
        }
        .padding(.horizontal, 13).padding(.vertical, 9).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(LinearGradient(colors: [TranscriptPalette.teal.opacity(0.17), TranscriptPalette.teal.opacity(0.07)], startPoint: .top, endPoint: .bottom)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(TranscriptPalette.teal.opacity(0.35), lineWidth: 0.8))
        .padding(.horizontal, 16).padding(.top, 10)
        .animation(.easeOut(duration: 0.25), value: digest)   // 中身が変わったときだけ、やわらかく切り替わる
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
}

/// 会話のリストの途中に入る、**更新ごとの「いまの話」**の目印（F83）。細い線と、控えめな文字（吹き出しとは、見分ける）：時刻・題・増えた要点。触れると、消せる。
struct LiveMarkRow: View {
    let mark: LiveMark
    let delete: () -> Void
    @StateObject private var hover = HoverState()

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Image(systemName: "diamond.fill").font(.system(size: 6)).foregroundStyle(TranscriptPalette.teal.opacity(0.8))
                Text(tr("いまの話")).vcFont(10, weight: .semibold).foregroundStyle(TranscriptPalette.teal.opacity(0.9))
                Text(mark.updatedAt.formatted(.dateTime.hour().minute())).vcFont(10).monospacedDigit().foregroundStyle(.white.opacity(0.35))
                Rectangle().fill(TranscriptPalette.teal.opacity(0.25)).frame(height: 0.7)
                Button(action: delete) { Image(systemName: "trash").vcFont(10) }.buttonStyle(.plain).foregroundStyle(.white.opacity(0.5)).opacity(hover.on ? 1 : 0)
                    .help(tr("この目印を消す（発話は、残ります）")).accessibilityLabel(tr("この目印を消す"))
            }
            Text(mark.topic).vcFont(12, weight: .semibold).foregroundStyle(.white.opacity(0.85)).padding(.leading, 14)
            ForEach(Array(mark.newPoints.enumerated()), id: \.offset) { _, point in
                Text("• " + point).vcFont(11).foregroundStyle(.white.opacity(0.6)).fixedSize(horizontal: false, vertical: true).padding(.leading, 14)
            }
        }
        .padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading)
        .onHover { hover.on = $0 }
        .accessibilityElement(children: .combine)
    }
}
