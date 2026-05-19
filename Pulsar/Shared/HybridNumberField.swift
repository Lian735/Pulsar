import AppKit
import SwiftUI

struct HybridNumberField: View {
        let title: String
        @Binding var value: Double
        let range: ClosedRange<Double>
        let format: String
        let defaultValue: Double?
        
        @State private var isDragging = false
        @FocusState private var isFocused: Bool
        @State private var dragStartValue: Double = 0.0

        var body: some View {
            HStack {
                Text(title)
                    .foregroundColor(.primary)
                
                Spacer()
                
                Group {
                    if isFocused {
                        TextField("", value: $value, format: .number)
                            .textFieldStyle(.plain)
                            .focused($isFocused)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 60)
                            .onSubmit { isFocused = false }
                    } else {
                        Text(String(format: format, value))
                            .font(.system(.body, design: .monospaced))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(Color.secondary.opacity(0.1))
                            .cornerRadius(4)
                            .contentShape(Rectangle())
                            // Cursor-Logik
                            .onHover { inside in
                                if inside && !isDragging { NSCursor.resizeUpDown.set() }
                                else if !inside && !isDragging { NSCursor.arrow.set() }
                            }
                            // Die kombinierte Geste
                            .simultaneousGesture(
                                DragGesture(minimumDistance: 2)
                                    .onChanged { gesture in
                                        if !isDragging {
                                            isDragging = true
                                            dragStartValue = value
                                        }
                                        
                                        // SENSITIVITÄT: Höherer Teiler = langsamer/präziser
                                        let sensitivity = (range.upperBound - range.lowerBound) / 200
                                        let delta = -gesture.translation.height * sensitivity
                                        
                                        value = min(max(dragStartValue + delta, range.lowerBound), range.upperBound)
                                        NSCursor.resizeUpDown.set()
                                    }
                                    .onEnded { gesture in
                                        // Wenn sich die Maus kaum bewegt hat, war es ein Tap
                                        if abs(gesture.translation.height) < 5 {
                                            isFocused = true
                                        }
                                        isDragging = false
                                        NSCursor.arrow.set()
                                    }
                            )
                            .highPriorityGesture(
                                TapGesture(count: 2)
                                    .onEnded {
                                        if let defaultValue {
                                            value = min(max(defaultValue, range.lowerBound), range.upperBound)
                                        }
                                    }
                            )
                    }
                }
            }
            .padding(.vertical, 4)
        }
    }
