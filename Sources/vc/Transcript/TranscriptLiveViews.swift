import SwiftUI
import VCCore
import VCSkill

/// コピーする文字（いまの話・目印）：題の行と、要点の箇条書き。貼り付け先で、そのまま読める（Markdown の箇条書き）。
extension LiveDigest {
    var copyText: String { ([tr("いまの話") + "：" + topic] + points.map { "- " + $0 }).joined(separator: "\n") }
}
extension LiveMark {
    var copyText: String { ([topic] + (recent.map { [$0] } ?? []) + newPoints.map { "- " + $0 }).joined(separator: "\n") }
}

/// コピーしたあと、少しの間、チェックにする（画面の状態は、`ObservableObject` に持つ）。
@MainActor final class CopyFlash: ObservableObject {
    @Published var done = false
    func flash() {
        done = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.3) { [weak self] in self?.done = false }
    }
}

/// コピーの小さなボタン（押すと、チェックが、少し出る）。
private struct CopyButton: View {
    let text: String
    let copy: (String) -> Void
    @StateObject private var flash = CopyFlash()

    var body: some View {
        Button { copy(text); flash.flash() } label: {
            Image(systemName: flash.done ? "checkmark" : "doc.on.doc").font(.system(size: 10.5, weight: .semibold)).frame(width: 16, height: 16)
                .foregroundStyle(flash.done ? TranscriptPalette.teal : .white.opacity(0.55))
        }
        .buttonStyle(.plain).help(tr("コピー")).accessibilityLabel(tr("コピー"))
    }
}

/// 会話の面の上に、固定で出す帯（SPEC F83）：**いまの話題**と、**ここまでの要点**（途中結果。更新のたびに、上書きされる）。スクロールしても、残る。
/// - **帯のどこを押しても、開閉**する。閉じているときは、題と、要点の 1 つめ（残りの数は、右に）。開くと、すべて。
/// - 更新中は、前の内容を残して、上の縁に、光が流れる。失敗しても、前の内容のまま、小さく知らせる。**新しく増えた要点**には、「新」の札が付く（数秒）。
struct LiveBanner: View {
    @ObservedObject var live: LiveDigestController
    @ObservedObject var session: TranscriptSession
    @ObservedObject var panel: TranscriptPanelState
    /// 文字を、クリップボードへ（窓の管理が、渡す）。
    let copy: (String) -> Void

    var body: some View {
        if let digest = live.state.digest {
            card(digest)
        } else if session.isActive {
            waiting
        }
    }

    /// まだ、何もない：発話がたまると、出る。
    private var waiting: some View {
        HStack(spacing: 10) {
            LiveBadge()
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 8) {
                    Text(tr("いまの話")).vcFont(11, weight: .semibold).foregroundStyle(TranscriptPalette.teal)
                    if live.status != .idle { statusLabel(updatedAt: Date()) }   // 最初の更新が、失敗し続けても、「聞いています」のままに、しない
                }
                Text(tr("話を聞いています。発話がたまると、ここに「いまの話」が出ます。")).vcFont(11.5).foregroundStyle(.white.opacity(0.55)).lineLimit(2)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 9).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.16), style: StrokeStyle(lineWidth: 0.8, dash: [4, 3])))
        .padding(.horizontal, 16).padding(.top, 10)
    }

    private func card(_ digest: LiveDigest) -> some View {
        let open = panel.digestOpen
        let shown = open ? digest.points : Array(digest.points.prefix(1))
        let rest = digest.points.count - shown.count
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                LiveBadge()
                Text(tr("いまの話")).vcFont(11, weight: .semibold).foregroundStyle(TranscriptPalette.teal)
                statusLabel(updatedAt: digest.updatedAt)
                Spacer(minLength: 6)
                CopyButton(text: digest.copyText, copy: copy)
                if digest.points.count > 1 {
                    HStack(spacing: 4) {
                        if rest > 0 { Text("+\(rest)").vcFont(10.5, weight: .semibold).foregroundStyle(TranscriptPalette.teal) }
                        Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold)).foregroundStyle(TranscriptPalette.teal).rotationEffect(.degrees(open ? 180 : 0))
                    }
                    .padding(.horizontal, 7).padding(.vertical, 3).background(Capsule().fill(TranscriptPalette.teal.opacity(0.14)))
                }
            }
            Text(digest.topic).vcFont(15, weight: .bold).foregroundStyle(.white).lineLimit(open ? 3 : 1)
            VStack(alignment: .leading, spacing: 5) {
                ForEach(Array(shown.enumerated()), id: \.offset) { _, point in
                    let fresh = live.freshPoints.contains(point)
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        Circle().fill(TranscriptPalette.teal.opacity(fresh ? 1 : 0.55)).frame(width: 5, height: 5).offset(y: -1)
                        Text(point).vcFont(12.5).foregroundStyle(.white.opacity(fresh ? 0.98 : 0.8)).lineLimit(open ? nil : 1).fixedSize(horizontal: false, vertical: true)
                        if fresh { NewBadge() }
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 11).frame(maxWidth: .infinity, alignment: .leading)
        .background(shape.fill(LinearGradient(colors: [TranscriptPalette.teal.opacity(0.20), TranscriptPalette.blue.opacity(0.08)], startPoint: .topLeading, endPoint: .bottomTrailing)))
        .overlay(alignment: .top) { if live.status == .updating { ShimmerEdge().clipShape(shape) } }
        .overlay(shape.strokeBorder(LinearGradient(colors: [TranscriptPalette.teal.opacity(0.55), TranscriptPalette.teal.opacity(0.12)], startPoint: .top, endPoint: .bottom), lineWidth: 0.9))
        .shadow(color: TranscriptPalette.teal.opacity(0.14), radius: 10, y: 3)
        .contentShape(shape)
        .onTapGesture { if digest.points.count > 1 { withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { panel.digestOpen.toggle() } } }
        .animation(.easeOut(duration: 0.25), value: digest)   // 中身が変わったときだけ、やわらかく切り替わる
        .padding(.horizontal, 16).padding(.top, 10)
        .help(digest.points.count > 1 ? (open ? tr("押すと、閉じます") : tr("押すと、要点を、すべて見られます")) : "")
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    @ViewBuilder private func statusLabel(updatedAt: Date) -> some View {
        switch live.status {
        case .updating:
            HStack(spacing: 4) { ProgressView().controlSize(.mini); Text(tr("更新中…")).vcFont(10) }.foregroundStyle(.white.opacity(0.55))
        case let .failed(why):
            Label(tr("更新できませんでした"), systemImage: "exclamationmark.triangle.fill").vcFont(10).foregroundStyle(TranscriptPalette.orange).help(why)
        case .idle:
            Text(updatedAt.formatted(.dateTime.hour().minute())).vcFont(10.5).monospacedDigit().foregroundStyle(.white.opacity(0.4))
        }
    }
}

/// 「いまの話」の印（丸い、光る札）。
private struct LiveBadge: View {
    var body: some View {
        ZStack {
            Circle().fill(TranscriptPalette.brand).frame(width: 20, height: 20)
            Image(systemName: "sparkles").font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
        }
        .shadow(color: TranscriptPalette.teal.opacity(0.45), radius: 4)
        .accessibilityHidden(true)
    }
}

/// 新しく増えた要点の札。
private struct NewBadge: View {
    var body: some View {
        Text(tr("新")).font(.system(size: 9, weight: .heavy)).foregroundStyle(.black.opacity(0.75))
            .padding(.horizontal, 5).padding(.vertical, 1).background(Capsule().fill(TranscriptPalette.teal))
            .accessibilityLabel(tr("新しい要点"))
    }
}

/// 更新中：上の縁を、光が流れる（動きを減らす設定では、止まった線）。
private struct ShimmerEdge: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { context in
            GeometryReader { proxy in
                let phase = reduceMotion ? 0.5 : (context.date.timeIntervalSinceReferenceDate / 1.4).truncatingRemainder(dividingBy: 1)
                Capsule().fill(LinearGradient(colors: [.clear, TranscriptPalette.teal, .clear], startPoint: .leading, endPoint: .trailing))
                    .frame(width: proxy.size.width * 0.4, height: 2)
                    .offset(x: (proxy.size.width * 1.4) * phase - proxy.size.width * 0.2, y: 0)
            }
        }
        .frame(height: 2).allowsHitTesting(false)
    }
}

/// 会話のリストの途中に入る、**更新ごとの「いまの話」**の目印（F83）：左に、時間の線と点（時刻の区切り・吹き出しとは、見分ける）。題と、**増えた要点**（「＋」）。触れると、消せる。
struct LiveMarkRow: View {
    let mark: LiveMark
    let copy: (String) -> Void
    let delete: () -> Void
    @StateObject private var hover = HoverState()

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(spacing: 0) {
                Circle().fill(TranscriptPalette.teal).frame(width: 8, height: 8).shadow(color: TranscriptPalette.teal.opacity(0.6), radius: 3).padding(.top, 3)
                Rectangle().fill(LinearGradient(colors: [TranscriptPalette.teal.opacity(0.5), TranscriptPalette.teal.opacity(0.05)], startPoint: .top, endPoint: .bottom)).frame(width: 1.5)
            }
            .frame(width: 10)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(tr("いまの話")).vcFont(10, weight: .bold).foregroundStyle(TranscriptPalette.teal)
                    Text(mark.updatedAt.formatted(.dateTime.hour().minute())).vcFont(10).monospacedDigit().foregroundStyle(.white.opacity(0.38))
                    Spacer(minLength: 4)
                    CopyButton(text: mark.copyText, copy: copy).opacity(hover.on ? 1 : 0)
                    Button(action: delete) { Image(systemName: "xmark.circle.fill").vcFont(12) }.buttonStyle(.plain).foregroundStyle(.white.opacity(0.45)).opacity(hover.on ? 1 : 0)
                        .help(tr("この目印を消す（発話は、残ります）")).accessibilityLabel(tr("この目印を消す"))
                }
                Text(mark.topic).vcFont(13, weight: .semibold).foregroundStyle(.white.opacity(0.92))
                if let recent = mark.recent {   // この間に、言ったこと（要点が、増えなくても、いつも出る）
                    Text(recent).vcFont(12).foregroundStyle(.white.opacity(0.78)).fixedSize(horizontal: false, vertical: true)
                }
                ForEach(Array(mark.newPoints.enumerated()), id: \.offset) { _, point in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("+").font(.system(size: 11, weight: .bold)).foregroundStyle(TranscriptPalette.teal)
                        Text(point).vcFont(11.5).foregroundStyle(.white.opacity(0.68)).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(.horizontal, 11).padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(TranscriptPalette.teal.opacity(0.08)))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(TranscriptPalette.teal.opacity(0.18), lineWidth: 0.7))
        }
        .padding(.vertical, 8)
        .onHover { hover.on = $0 }
        .accessibilityElement(children: .combine)
    }
}
