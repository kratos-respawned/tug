import SwiftUI

struct SplitStack<Top: View, Bottom: View>: View {
    @AppStorage("listHeight") private var listHeight = 300.0
    @State private var heightAtDragStart: Double?
    @ViewBuilder let top: Top
    @ViewBuilder let bottom: Bottom

    var body: some View {
        GeometryReader { proxy in
            let shown = fitted(listHeight, in: proxy.size.height)
            VStack(spacing: 0) {
                top.frame(height: shown)
                Hairline()
                bottom.frame(maxHeight: .infinity)
            }
            .overlay(alignment: .top) {
                Color.clear
                    .frame(height: 9)
                    .contentShape(.rect)
                    .pointerStyle(.rowResize)
                    .offset(y: shown - 4)
                    .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                        .onChanged { drag in
                            let start = heightAtDragStart ?? shown
                            heightAtDragStart = start
                            listHeight = fitted(start + drag.translation.height, in: proxy.size.height)
                        }
                        .onEnded { _ in heightAtDragStart = nil })
                    .accessibilityElement()
                    .accessibilityLabel("List and detail divider")
                    .accessibilityAdjustableAction { direction in
                        listHeight = fitted(shown + (direction == .increment ? 40 : -40), in: proxy.size.height)
                    }
            }
        }
    }

    private func fitted(_ height: Double, in total: Double) -> Double {
        min(max(height, 120), max(120, total - 240))
    }
}
