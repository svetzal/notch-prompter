import NotchPrompterKit
import SwiftUI

/// The prompter: the notch grown downwards, with the script inside it.
///
/// The panel is pure black and clipped to a ``NotchShape``, so it merges
/// with the hardware notch in light and dark mode alike. The text starts
/// just under the camera housing, at the placement's top inset, and the
/// reading line sits half a line below that, as close to the lens as the
/// panel allows. The line being read is at full strength and the rest are
/// dimmed. The view only draws: the position for each frame comes from the
/// Kit's scroll engine, evaluated at the frame's timestamp.
struct PrompterView: View {

    let controller: PrompterController

    private var isAnimating: Bool {
        switch controller.session.phase {
        case .countingDown, .live: true
        default: false
        }
    }

    var body: some View {
        TimelineView(.animation(paused: !isAnimating)) { context in
            PrompterFace(
                session: controller.session,
                settings: controller.settings,
                topInset: controller.placement?.topInset ?? PrompterPlacement.topInsetWithoutNotch,
                date: context.date
            )
        }
        // The placement already leaves room for the notch; do not let the
        // system's safe area push the text down a second time.
        .ignoresSafeArea()
    }
}

/// The prompter at one moment. Everything it shows is passed in, so it can
/// be drawn without a panel or a running take.
struct PrompterFace: View {

    let session: TakeSession
    let settings: PrompterSettings
    let topInset: CGFloat
    let date: Date

    var body: some View {
        ZStack(alignment: .top) {
            if session.isScriptHidden {
                EmptyView()
            } else if let remaining = session.countdownRemaining(at: date) {
                Text("\(remaining)")
                    .font(.system(size: settings.fontSize * 2, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .minimumScaleFactor(0.5)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                PrompterLines(layout: session.scroll.layout, position: session.position(at: date), settings: settings)
            }
        }
        .padding(.top, topInset)
        .padding(.bottom, PrompterPlacement.statusRowHeight)
        .padding(.horizontal, PrompterPlacement.earRadius)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .bottom) {
            PrompterStatusRow(session: session, settings: settings, date: date)
                .frame(maxWidth: session.isScriptHidden ? nil : settings.textWidth)
                .frame(height: PrompterPlacement.statusRowHeight)
        }
        .background(Color.black)
        .clipShape(
            NotchShape(
                topCornerRadius: PrompterPlacement.earRadius,
                bottomCornerRadius: PrompterPlacement.bottomCornerRadius
            )
        )
    }
}

/// The visible window of lines, offset smoothly by the fractional position.
private struct PrompterLines: View {

    let layout: PrompterLayout
    let position: Double
    let settings: PrompterSettings

    var body: some View {
        let lineHeight = settings.lineHeight
        let current = Int(position.rounded(.down))
        let first = max(0, current - 1)
        let last = min(layout.lines.count, current + settings.visibleLines + 2)
        ZStack(alignment: .topLeading) {
            ForEach(first..<max(first, last), id: \.self) { index in
                PrompterLineView(line: layout.lines[index], isCurrent: index == current, fontSize: settings.fontSize)
                    .frame(width: settings.textWidth, height: lineHeight, alignment: .leading)
                    .offset(y: (Double(index) - position + 0.5) * lineHeight)
            }
            if current >= layout.lines.count - 1 {
                Text(layout.lines.isEmpty ? "No script" : "End")
                    .font(.system(size: settings.fontSize * 0.6, weight: .medium))
                    .foregroundStyle(.white.opacity(0.4))
                    .frame(width: settings.textWidth, height: lineHeight)
                    .offset(y: (Double(layout.lines.count) - position + 0.5) * lineHeight)
            }
        }
        .frame(width: settings.textWidth, alignment: .topLeading)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .clipped()
        // Lines fade in at the bottom and out at the top instead of being cut off.
        .mask {
            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0),
                    .init(color: .black, location: settings.topFade),
                    .init(color: .black, location: 1 - settings.bottomFade),
                    .init(color: .clear, location: 1)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
    }
}

private struct PrompterLineView: View {

    let line: PrompterLine
    let isCurrent: Bool
    let fontSize: Double

    var body: some View {
        content
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .opacity(isCurrent ? 1 : 0.45)
            .overlay(alignment: .leading) {
                if line.startsBlock, line.kind == .speech {
                    Circle()
                        .fill(.white.opacity(0.35))
                        .frame(width: 5, height: 5)
                        .offset(x: -10)
                }
            }
    }

    @ViewBuilder
    private var content: some View {
        switch line.kind {
        case .speech:
            Text(line.text)
                .font(.system(size: fontSize, weight: .semibold))
                .foregroundStyle(.white)
        case .note:
            Text(line.text)
                .font(.system(size: fontSize, weight: .semibold).italic())
                .foregroundStyle(.yellow)
        case .pause(let seconds):
            Label("Pause \(seconds.formatted(.number.precision(.fractionLength(0...1))))s", systemImage: "pause.circle")
                .font(.system(size: fontSize * 0.7, weight: .medium))
                .foregroundStyle(.cyan)
                .frame(maxWidth: .infinity)
        }
    }
}

/// The row under the script: what the take is doing, and the speed. With
/// the script hidden, what the take is doing is all that is left.
///
/// Only a take that is really recording gets the red badge. Every other
/// state is plain, dimmed text, so the difference shows in shape and words
/// as well as colour. Nothing here moves but the time: the row is near the
/// lens, and the reader's eyes should stay on the script.
private struct PrompterStatusRow: View {

    let session: TakeSession
    let settings: PrompterSettings
    let date: Date

    var body: some View {
        // At the narrowest width there is not always room for everything.
        // The recording badge is never cut short.
        ViewThatFits(in: .horizontal) {
            row(showsSpeed: true, namesMarker: true)
            row(showsSpeed: false, namesMarker: true)
            row(showsSpeed: false, namesMarker: false)
        }
        .font(.system(size: 11, weight: .medium).monospacedDigit())
        .foregroundStyle(.white.opacity(0.6))
        .lineLimit(1)
    }

    private func row(showsSpeed: Bool, namesMarker: Bool) -> some View {
        HStack(spacing: 8) {
            status
            if let notice = session.markerNotice(at: date) {
                MarkerLabel(notice: notice, isNamed: notice.isNew && namesMarker)
                    .fixedSize()
            }
            if !session.isScriptHidden {
                Spacer(minLength: 0)
                if case .live(.recording, _) = session.phase, !session.scroll.isPlaying {
                    Text("Paused")
                        .fixedSize()
                        .accessibilityLabel("Scroll paused")
                }
                if showsSpeed {
                    Text("\(Int(settings.wordsPerMinute)) wpm")
                        .fixedSize()
                }
            }
        }
    }

    @ViewBuilder
    private var status: some View {
        let status = session.status(at: date)
        switch status {
        case .ready:
            EmptyView()
        case .recording(let elapsed):
            RecordingBadge(elapsed: elapsed)
                .fixedSize()
                .accessibilityElement()
                .accessibilityLabel(status.label)
                .accessibilityAddTraits(.updatesFrequently)
        default:
            Text(status.label)
        }
    }
}

/// A filled red badge with a dot, "REC", and the time.
private struct RecordingBadge: View {

    let elapsed: TimeInterval

    var body: some View {
        HStack(spacing: 5) {
            Circle().frame(width: 6, height: 6)
            Text("REC").fontWeight(.bold)
            Text(ElapsedTime.format(elapsed))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 7)
        .padding(.vertical, 2)
        // Dark enough for white text to stay readable on it.
        .background(Color(red: 0.76, green: 0.11, blue: 0.11), in: Capsule())
    }
}

/// A flag and the number of markers. A new one is white for a moment, and
/// named when there is room, so that a glance confirms it.
private struct MarkerLabel: View {

    let notice: MarkerNotice
    let isNamed: Bool

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: "flag.fill").font(.system(size: 9))
            Text(isNamed ? "Marker \(notice.count)" : "\(notice.count)")
        }
        .foregroundStyle(.white.opacity(notice.isNew ? 1 : 0.6))
        .accessibilityElement()
        .accessibilityLabel("Markers: \(notice.count)")
    }
}
