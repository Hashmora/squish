//
//  ProgressPanelView.swift
//  Squish
//

import SwiftUI

// MARK: – Single task row

struct TaskRowView: View {
    @ObservedObject var task: CompressionTask

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {

            // ── Title row ──────────────────────────────────────────────
            HStack(spacing: 7) {
                Text(task.archiveName)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer()

                Text(percentLabel)
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundColor(percentColor)
            }

            // ── Progress bar ───────────────────────────────────────────
            ProgressView(value: task.progress)
                .progressViewStyle(.linear)
                .tint(barColor)

            // ── Status / Cancel row ────────────────────────────────────
            HStack {
                Text(task.statusText)
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)

                Spacer()

                if !task.isFinished && !task.isCancelled {
                    Button(action: { task.cancel() }) {
                        Text("Cancel")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(.red.opacity(0.85))
                    }
                    .buttonStyle(.plain)
                    .contentShape(Rectangle())
                }
            }
        }
        .padding(10)
        .background(Color(NSColor.windowBackgroundColor).opacity(0.55))
        .cornerRadius(9)
    }

    // MARK: helpers
    private var barColor: Color {
        if task.isCancelled { return .red }
        if task.isCompleted { return .green }
        return .orange
    }

    private var percentLabel: String {
        if task.isCancelled { return "Cancelled" }
        if task.isCompleted { return "Done ✓" }
        return "\(Int(task.progress * 100))%"
    }

    private var percentColor: Color {
        if task.isCancelled { return .red }
        if task.isCompleted { return .green }
        return .secondary
    }
}

// MARK: – Panel root view

struct ProgressPanelView: View {
    @ObservedObject var manager: ProgressPanelManager

    var body: some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(spacing: 6) {
                ForEach(manager.tasks) { task in
                    TaskRowView(task: task)
                        .transition(.asymmetric(
                            insertion: .move(edge: .trailing).combined(with: .opacity),
                            removal:   .move(edge: .trailing).combined(with: .opacity)
                        ))
                }
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .top)
            .animation(.spring(response: 0.3, dampingFraction: 0.82), value: manager.tasks.count)
        }
        .background(.ultraThinMaterial)
        .modifier(AlwaysVisibleScrollIndicator())
    }
}

// Forces the scrollbar to stay visible instead of only fading in on hover,
// so it's obvious the list can be scrolled once it exceeds the screen
// height. Falls back to the default (hover-fade) scroller on older macOS.
private struct AlwaysVisibleScrollIndicator: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 13.0, *) {
            content.scrollIndicators(.visible)
        } else {
            content
        }
    }
}
