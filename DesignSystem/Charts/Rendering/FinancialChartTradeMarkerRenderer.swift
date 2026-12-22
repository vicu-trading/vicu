import SwiftUI

@MainActor
enum FinancialChartTradeMarkerRenderer {
    static func draw(
        context: inout GraphicsContext,
        markers: [FinancialChartPlacedTradeMarker],
        kind: FinancialChartKind,
        style: FinancialChartStyle,
        isDarkMode: Bool,
        opacity: Double = 1.0,
        scale: CGFloat = 1.0,
        cutoutColor: Color? = nil,
        excludedAnchorPoint: CGPoint? = nil
    ) {
        guard !markers.isEmpty, opacity > 0.01 else {
            return
        }

        let s = max(scale, 0.5)
        let resolvedCutoutColor = cutoutColor ?? (isDarkMode ? Color.black : Color.white)

        let drawBody: (inout GraphicsContext) -> Void = { ctx in
            switch kind {
            case .line, .area:
                var buyStems = Path()
                var sellStems = Path()
                var anchorCutouts = Path()
                var buyDots = Path()
                var sellDots = Path()

                let cutoutRadius: CGFloat = 3.3 * s
                let dotRadius: CGFloat = 2.15 * s
                let skipDistance: CGFloat = 5.0 * s

                for marker in markers {
                    let dx = marker.badgeCenter.x - marker.anchorPoint.x
                    let dy = marker.badgeCenter.y - marker.anchorPoint.y
                    let dist = hypot(dx, dy)
                    if dist > 4.0 * s {
                        var stem = Path()
                        stem.move(to: marker.anchorPoint)
                        stem.addLine(to: marker.badgeCenter)
                        if marker.side == .buy {
                            buyStems.addPath(stem)
                        } else {
                            sellStems.addPath(stem)
                        }
                    }

                    if let excluded = excludedAnchorPoint,
                       hypot(marker.anchorPoint.x - excluded.x, marker.anchorPoint.y - excluded.y) <= skipDistance {
                        continue
                    }

                    let cutoutRect = CGRect(
                        x: marker.anchorPoint.x - cutoutRadius,
                        y: marker.anchorPoint.y - cutoutRadius,
                        width: cutoutRadius * 2,
                        height: cutoutRadius * 2
                    )
                    anchorCutouts.addEllipse(in: cutoutRect)

                    let dotRect = CGRect(
                        x: marker.anchorPoint.x - dotRadius,
                        y: marker.anchorPoint.y - dotRadius,
                        width: dotRadius * 2,
                        height: dotRadius * 2
                    )
                    if marker.side == .buy {
                        buyDots.addEllipse(in: dotRect)
                    } else {
                        sellDots.addEllipse(in: dotRect)
                    }
                }

                let stemStyle = StrokeStyle(lineWidth: 1.15 * s, lineCap: .round)
                if !buyStems.isEmpty {
                    ctx.stroke(buyStems, with: .color(style.positiveColor.opacity(isDarkMode ? 0.72 : 0.60)), style: stemStyle)
                }
                if !sellStems.isEmpty {
                    ctx.stroke(sellStems, with: .color(style.negativeColor.opacity(isDarkMode ? 0.72 : 0.60)), style: stemStyle)
                }
                if !anchorCutouts.isEmpty {
                    ctx.fill(anchorCutouts, with: .color(resolvedCutoutColor))
                }
                if !buyDots.isEmpty {
                    ctx.fill(buyDots, with: .color(style.positiveColor))
                }
                if !sellDots.isEmpty {
                    ctx.fill(sellDots, with: .color(style.negativeColor))
                }

            case .candles:
                var buyPointers = Path()
                var sellPointers = Path()
                let badgeRadius = (FinancialChartTradeMarkerLayout.badgeDiameter * s) * 0.5

                for marker in markers {
                    let tipX = marker.anchorPoint.x
                    let tipY = marker.anchorPoint.y
                    let baseHalfWidth: CGFloat = 2.6 * s

                    if marker.isBelowAnchor {
                        let baseY = min(marker.badgeCenter.y - badgeRadius + 1.5 * s, tipY + 5.5 * s)
                        if baseY > tipY + 1.0 * s {
                            buyPointers.move(to: CGPoint(x: tipX, y: tipY))
                            buyPointers.addLine(to: CGPoint(x: tipX - baseHalfWidth, y: baseY))
                            buyPointers.addLine(to: CGPoint(x: tipX + baseHalfWidth, y: baseY))
                            buyPointers.closeSubpath()
                        }
                    } else {
                        let baseY = max(marker.badgeCenter.y + badgeRadius - 1.5 * s, tipY - 5.5 * s)
                        if baseY < tipY - 1.0 * s {
                            sellPointers.move(to: CGPoint(x: tipX, y: tipY))
                            sellPointers.addLine(to: CGPoint(x: tipX - baseHalfWidth, y: baseY))
                            sellPointers.addLine(to: CGPoint(x: tipX + baseHalfWidth, y: baseY))
                            sellPointers.closeSubpath()
                        }
                    }
                }

                if !buyPointers.isEmpty {
                    ctx.fill(buyPointers, with: .color(style.positiveColor.opacity(0.92)))
                }
                if !sellPointers.isEmpty {
                    ctx.fill(sellPointers, with: .color(style.negativeColor.opacity(0.92)))
                }
            }

            var buyHalos = Path()
            var sellHalos = Path()
            var lightShadows = Path()
            var badgeCutouts = Path()
            var buyBadges = Path()
            var sellBadges = Path()
            var buySignalRings = Path()
            var sellSignalRings = Path()
            var signalFaces = Path()
            var pipCutouts = Path()
            var buyPips = Path()
            var sellPips = Path()

            var hasBuy = false
            var hasSell = false

            let haloRadius: CGFloat = 9.8 * s
            let cutoutRingRadius: CGFloat = 8.8 * s
            let badgeRadius: CGFloat = (FinancialChartTradeMarkerLayout.badgeDiameter * s) * 0.5
            let pipOuterRadius: CGFloat = 2.6 * s
            let pipInnerRadius: CGFloat = 1.65 * s

            for marker in markers {
                let center = marker.badgeCenter

                if isDarkMode {
                    let haloRect = CGRect(
                        x: center.x - haloRadius,
                        y: center.y - haloRadius,
                        width: haloRadius * 2,
                        height: haloRadius * 2
                    )
                    if marker.side == .buy {
                        buyHalos.addEllipse(in: haloRect)
                    } else {
                        sellHalos.addEllipse(in: haloRect)
                    }
                } else {
                    let shadowRect = CGRect(
                        x: center.x - cutoutRingRadius,
                        y: center.y - cutoutRingRadius + 1.0 * s,
                        width: cutoutRingRadius * 2,
                        height: cutoutRingRadius * 2
                    )
                    lightShadows.addEllipse(in: shadowRect)
                }

                let cutoutRect = CGRect(
                    x: center.x - cutoutRingRadius,
                    y: center.y - cutoutRingRadius,
                    width: cutoutRingRadius * 2,
                    height: cutoutRingRadius * 2
                )
                badgeCutouts.addEllipse(in: cutoutRect)

                let badgeRect = CGRect(
                    x: center.x - badgeRadius,
                    y: center.y - badgeRadius,
                    width: badgeRadius * 2,
                    height: badgeRadius * 2
                )
                if marker.isSignal {
                    let ringRect = badgeRect.insetBy(dx: 0.75 * s, dy: 0.75 * s)
                    signalFaces.addEllipse(in: badgeRect)
                    if marker.side == .buy {
                        buySignalRings.addEllipse(in: ringRect)
                    } else {
                        sellSignalRings.addEllipse(in: ringRect)
                    }
                } else if marker.side == .buy {
                    hasBuy = true
                    buyBadges.addEllipse(in: badgeRect)
                } else {
                    hasSell = true
                    sellBadges.addEllipse(in: badgeRect)
                }

                if marker.clusterCount > 1 {
                    let pipCenter = CGPoint(x: center.x + 5.7 * s, y: center.y - 5.5 * s)
                    pipCutouts.addEllipse(
                        in: CGRect(
                            x: pipCenter.x - pipOuterRadius,
                            y: pipCenter.y - pipOuterRadius,
                            width: pipOuterRadius * 2,
                            height: pipOuterRadius * 2
                        )
                    )
                    let innerRect = CGRect(
                        x: pipCenter.x - pipInnerRadius,
                        y: pipCenter.y - pipInnerRadius,
                        width: pipInnerRadius * 2,
                        height: pipInnerRadius * 2
                    )
                    if marker.side == .buy {
                        buyPips.addEllipse(in: innerRect)
                    } else {
                        sellPips.addEllipse(in: innerRect)
                    }
                }
            }

            if isDarkMode {
                if !buyHalos.isEmpty {
                    ctx.fill(buyHalos, with: .color(style.positiveColor.opacity(0.24)))
                }
                if !sellHalos.isEmpty {
                    ctx.fill(sellHalos, with: .color(style.negativeColor.opacity(0.24)))
                }
            } else if !lightShadows.isEmpty {
                ctx.fill(lightShadows, with: .color(Color.black.opacity(0.10)))
            }

            if !badgeCutouts.isEmpty {
                ctx.fill(badgeCutouts, with: .color(resolvedCutoutColor))
            }
            if !buyBadges.isEmpty {
                ctx.fill(buyBadges, with: .color(style.positiveColor))
            }
            if !sellBadges.isEmpty {
                ctx.fill(sellBadges, with: .color(style.negativeColor))
            }
            if !signalFaces.isEmpty {
                ctx.fill(signalFaces, with: .color(resolvedCutoutColor))
            }
            let ringStyle = StrokeStyle(lineWidth: 1.5 * s)
            if !buySignalRings.isEmpty {
                ctx.stroke(buySignalRings, with: .color(style.positiveColor), style: ringStyle)
            }
            if !sellSignalRings.isEmpty {
                ctx.stroke(sellSignalRings, with: .color(style.negativeColor), style: ringStyle)
            }

            let glyphFont = Font.system(size: 8.6 * s, weight: .heavy, design: .rounded)
            let buyGlyph = hasBuy
                ? ctx.resolve(Text(verbatim: "B").font(glyphFont).foregroundStyle(Color.white))
                : nil
            let sellGlyph = hasSell
                ? ctx.resolve(Text(verbatim: "S").font(glyphFont).foregroundStyle(Color.white))
                : nil

            let hasSignals = markers.contains(where: \.isSignal)
            let buySignalGlyph = hasSignals
                ? ctx.resolve(Text(verbatim: "B").font(glyphFont).foregroundStyle(style.positiveColor))
                : nil
            let sellSignalGlyph = hasSignals
                ? ctx.resolve(Text(verbatim: "S").font(glyphFont).foregroundStyle(style.negativeColor))
                : nil

            for marker in markers {
                let glyphPoint = CGPoint(x: marker.badgeCenter.x, y: marker.badgeCenter.y + 0.15 * s)
                if marker.isSignal {
                    if let glyph = marker.side == .buy ? buySignalGlyph : sellSignalGlyph {
                        ctx.draw(glyph, at: glyphPoint, anchor: .center)
                    }
                } else if marker.side == .buy, let buyGlyph {
                    ctx.draw(buyGlyph, at: glyphPoint, anchor: .center)
                } else if marker.side == .sell, let sellGlyph {
                    ctx.draw(sellGlyph, at: glyphPoint, anchor: .center)
                }
            }

            if !pipCutouts.isEmpty {
                ctx.fill(pipCutouts, with: .color(resolvedCutoutColor))
            }
            if !buyPips.isEmpty {
                ctx.fill(buyPips, with: .color(style.positiveColor))
            }
            if !sellPips.isEmpty {
                ctx.fill(sellPips, with: .color(style.negativeColor))
            }
        }

        if opacity < 0.999 {
            context.drawLayer { layer in
                layer.opacity = opacity
                drawBody(&layer)
            }
        } else {
            drawBody(&context)
        }
    }
}
