import CoreGraphics
import Foundation

enum FinancialChartTradeMarkerLayout {
    static let badgeDiameter: CGFloat = 15.0
    static let minHorizontalSpacing: CGFloat = 18.0
    static let lineStemCenterOffset: CGFloat = 16.0
    static let candleBadgeOffset: CGFloat = 13.0
    static let candleWickGap: CGFloat = 2.5

    static func place(
        markers: [FinancialChartTradeMarker],
        displayPoints: [FinancialChartPoint],
        kind: FinancialChartKind,
        coordinateSystem: FinancialChartCoordinateSystem,
        scale: CGFloat = 1.0
    ) -> [FinancialChartPlacedTradeMarker] {
        guard markers.contains(where: \.isSignal) else {
            return placeGroup(markers: markers, displayPoints: displayPoints, kind: kind, coordinateSystem: coordinateSystem, scale: scale)
        }
        let fills = placeGroup(markers: markers.filter { !$0.isSignal }, displayPoints: displayPoints, kind: kind, coordinateSystem: coordinateSystem, scale: scale)
        var signals = placeGroup(markers: markers.filter(\.isSignal), displayPoints: displayPoints, kind: kind, coordinateSystem: coordinateSystem, scale: scale)
        let resolvedScale = max(scale, 0.5)
        let step = (badgeDiameter + 3) * resolvedScale
        let halfBadge = (badgeDiameter * resolvedScale) * 0.5
        let topLimit = max(coordinateSystem.plotRect.minY - 8.0 * resolvedScale, halfBadge + 2.0)
        let bottomLimit = min(coordinateSystem.plotRect.maxY + 4.0 * resolvedScale, coordinateSystem.canvasSize.height - halfBadge - 2.0)

        var occupied = fills
        occupied.reserveCapacity(fills.count + signals.count)

        for index in signals.indices {
            signals[index].isSignal = true
            let center = signals[index].badgeCenter
            let overlaps: (CGPoint) -> Bool = { candidate in
                occupied.contains {
                    abs($0.badgeCenter.x - candidate.x) < step && abs($0.badgeCenter.y - candidate.y) < step
                }
            }
            if overlaps(center) {
                let primaryDir: CGFloat = signals[index].isBelowAnchor ? 1 : -1
                let candidates = [
                    CGPoint(x: center.x, y: center.y + primaryDir * step),
                    CGPoint(x: center.x, y: center.y - primaryDir * step),
                    CGPoint(x: center.x, y: center.y + primaryDir * step * 2),
                    CGPoint(x: center.x, y: center.y - primaryDir * step * 2)
                ]
                if let resolved = candidates.first(where: { $0.y >= topLimit && $0.y <= bottomLimit && !overlaps($0) }) {
                    signals[index].badgeCenter = resolved
                } else {
                    signals[index].badgeCenter.y = min(max(center.y + primaryDir * step, topLimit), bottomLimit)
                }
            }
            occupied.append(signals[index])
        }
        return signals + fills
    }

    private static func placeGroup(
        markers: [FinancialChartTradeMarker],
        displayPoints: [FinancialChartPoint],
        kind: FinancialChartKind,
        coordinateSystem: FinancialChartCoordinateSystem,
        scale: CGFloat
    ) -> [FinancialChartPlacedTradeMarker] {
        guard !markers.isEmpty, !displayPoints.isEmpty else {
            return []
        }

        let resolvedScale = max(scale, 0.5)
        let plotRect = coordinateSystem.plotRect
        guard plotRect.width > 1, plotRect.height > 1 else {
            return []
        }

        let visibleSlice = visibleMarkersSlice(in: markers, xDomain: coordinateSystem.xDomain)
        guard !visibleSlice.isEmpty else {
            return []
        }

        var buyMarkers: [FinancialChartTradeMarker] = []
        var sellMarkers: [FinancialChartTradeMarker] = []
        buyMarkers.reserveCapacity(visibleSlice.count)
        sellMarkers.reserveCapacity(visibleSlice.count)

        for marker in visibleSlice {
            switch marker.side {
            case .buy:
                buyMarkers.append(marker)
            case .sell:
                sellMarkers.append(marker)
            }
        }

        let minSpacing = minHorizontalSpacing * resolvedScale
        let buyClusters = cluster(buyMarkers, coordinateSystem: coordinateSystem, minSpacing: minSpacing)
        let sellClusters = cluster(sellMarkers, coordinateSystem: coordinateSystem, minSpacing: minSpacing)

        let bucketWidth = 10.0 * resolvedScale
        let buyPositions = Set(buyClusters.map { Int(($0.screenX / bucketWidth).rounded()) })
        let sellPositions = Set(sellClusters.map { Int(($0.screenX / bucketWidth).rounded()) })

        var placed: [FinancialChartPlacedTradeMarker] = []
        placed.reserveCapacity(buyClusters.count + sellClusters.count)

        for item in buyClusters {
            placed.append(
                placeCluster(
                    item,
                    side: .buy,
                    hasOppositeNearby: hasNearbyBucket(item.screenX, bucketWidth: bucketWidth, in: sellPositions),
                    displayPoints: displayPoints,
                    kind: kind,
                    coordinateSystem: coordinateSystem,
                    scale: resolvedScale
                )
            )
        }

        for item in sellClusters {
            placed.append(
                placeCluster(
                    item,
                    side: .sell,
                    hasOppositeNearby: hasNearbyBucket(item.screenX, bucketWidth: bucketWidth, in: buyPositions),
                    displayPoints: displayPoints,
                    kind: kind,
                    coordinateSystem: coordinateSystem,
                    scale: resolvedScale
                )
            )
        }

        return placed
    }

    private struct MarkerCluster {
        var representative: FinancialChartTradeMarker
        var screenX: CGFloat
        var clusterCount: Int
        var maxQuantity: Double
        var minLow: Double
        var maxHigh: Double
    }

    private static func visibleMarkersSlice(
        in markers: [FinancialChartTradeMarker],
        xDomain: ClosedRange<Double>
    ) -> ArraySlice<FinancialChartTradeMarker> {
        let lower = lowerBoundIndex(in: markers, forX: xDomain.lowerBound)
        let upper = upperBoundIndex(in: markers, forX: xDomain.upperBound)
        guard lower <= upper, lower < markers.count, upper >= 0 else {
            return markers[0..<0]
        }
        return markers[lower...upper]
    }

    private static func lowerBoundIndex(in markers: [FinancialChartTradeMarker], forX targetX: Double) -> Int {
        var low = 0
        var high = markers.count
        while low < high {
            let mid = (low + high) / 2
            if markers[mid].x < targetX {
                low = mid + 1
            } else {
                high = mid
            }
        }
        return low
    }

    private static func upperBoundIndex(in markers: [FinancialChartTradeMarker], forX targetX: Double) -> Int {
        var low = 0
        var high = markers.count
        while low < high {
            let mid = (low + high) / 2
            if markers[mid].x <= targetX {
                low = mid + 1
            } else {
                high = mid
            }
        }
        return low - 1
    }

    private static func cluster(
        _ markers: [FinancialChartTradeMarker],
        coordinateSystem: FinancialChartCoordinateSystem,
        minSpacing: CGFloat
    ) -> [MarkerCluster] {
        guard !markers.isEmpty else {
            return []
        }

        var clusters: [MarkerCluster] = []
        clusters.reserveCapacity(markers.count)

        for marker in markers {
            let screenX = coordinateSystem.x(for: marker.x)
            if var last = clusters.last, abs(screenX - last.screenX) < minSpacing {
                last.clusterCount += max(marker.fillCount, 1)
                last.minLow = min(last.minLow, marker.barLow)
                last.maxHigh = max(last.maxHigh, marker.barHigh)
                if marker.totalQuantity >= last.maxQuantity {
                    last.representative = marker
                    last.screenX = screenX
                    last.maxQuantity = marker.totalQuantity
                }
                clusters[clusters.count - 1] = last
            } else {
                clusters.append(
                    MarkerCluster(
                        representative: marker,
                        screenX: screenX,
                        clusterCount: max(marker.fillCount, 1),
                        maxQuantity: marker.totalQuantity,
                        minLow: marker.barLow,
                        maxHigh: marker.barHigh
                    )
                )
            }
        }

        return clusters
    }

    private static func hasNearbyBucket(_ screenX: CGFloat, bucketWidth: CGFloat, in buckets: Set<Int>) -> Bool {
        let bucket = Int((screenX / max(bucketWidth, 1)).rounded())
        return buckets.contains(bucket) || buckets.contains(bucket - 1) || buckets.contains(bucket + 1)
    }

    private static func placeCluster(
        _ cluster: MarkerCluster,
        side: FinancialChartTradeSide,
        hasOppositeNearby: Bool,
        displayPoints: [FinancialChartPoint],
        kind: FinancialChartKind,
        coordinateSystem: FinancialChartCoordinateSystem,
        scale: CGFloat
    ) -> FinancialChartPlacedTradeMarker {
        let plotRect = coordinateSystem.plotRect
        let halfBadge = (badgeDiameter * scale) * 0.5
        let stemOffset = lineStemCenterOffset * scale
        let clampedBadgeX = min(
            max(cluster.screenX, plotRect.minX + halfBadge + 1.5),
            plotRect.maxX - halfBadge - 1.5
        )

        switch kind {
        case .line, .area:
            let curvePrice = interpolatedCurvePrice(
                atX: cluster.representative.x,
                in: displayPoints,
                fallback: cluster.representative.barClose
            )
            let anchorY = min(max(coordinateSystem.y(for: curvePrice), plotRect.minY), plotRect.maxY)
            let anchorPoint = CGPoint(x: cluster.screenX, y: anchorY)

            let defaultBelow = side == .buy
            var isBelow = defaultBelow
            var badgeY = defaultBelow ? (anchorY + stemOffset) : (anchorY - stemOffset)

            let topLimit = max(plotRect.minY - 8.0 * scale, halfBadge + 2.0)
            let bottomLimit = min(plotRect.maxY + 4.0 * scale, coordinateSystem.canvasSize.height - halfBadge - 2.0)

            if isBelow && badgeY > bottomLimit {
                if !hasOppositeNearby && (anchorY - stemOffset) >= topLimit {
                    isBelow = false
                    badgeY = anchorY - stemOffset
                } else {
                    badgeY = bottomLimit
                }
            } else if !isBelow && badgeY < topLimit {
                if !hasOppositeNearby && (anchorY + stemOffset) <= bottomLimit {
                    isBelow = true
                    badgeY = anchorY + stemOffset
                } else {
                    badgeY = topLimit
                }
            }

            return FinancialChartPlacedTradeMarker(
                side: side,
                anchorPoint: anchorPoint,
                badgeCenter: CGPoint(x: clampedBadgeX, y: badgeY),
                isBelowAnchor: isBelow,
                clusterCount: cluster.clusterCount
            )

        case .candles:
            let matchedCandle = nearestPoint(atX: cluster.representative.x, in: displayPoints)
            let candleX = matchedCandle.map { coordinateSystem.x(for: $0.x) } ?? cluster.screenX
            let candleClampedX = min(
                max(candleX, plotRect.minX + halfBadge + 1.5),
                plotRect.maxX - halfBadge - 1.5
            )
            let effectiveLow = min(matchedCandle?.low ?? cluster.minLow, cluster.minLow)
            let effectiveHigh = max(matchedCandle?.high ?? cluster.maxHigh, cluster.maxHigh)

            let wickGap = candleWickGap * scale
            let badgeOffset = candleBadgeOffset * scale
            let topLimit = max(plotRect.minY - 12.0 * scale, halfBadge + 2.0)
            let bottomLimit = plotRect.maxY - halfBadge - 1.0

            if side == .buy {
                let lowY = coordinateSystem.y(for: effectiveLow)
                let anchorY = min(lowY + wickGap, bottomLimit - 6.0 * scale)
                let badgeY = min(max(anchorY + badgeOffset, topLimit), bottomLimit)
                return FinancialChartPlacedTradeMarker(
                    side: .buy,
                    anchorPoint: CGPoint(x: candleX, y: anchorY),
                    badgeCenter: CGPoint(x: candleClampedX, y: badgeY),
                    isBelowAnchor: true,
                    clusterCount: cluster.clusterCount
                )
            } else {
                let highY = coordinateSystem.y(for: effectiveHigh)
                let anchorY = max(highY - wickGap, topLimit + 6.0 * scale)
                let badgeY = min(max(anchorY - badgeOffset, topLimit), bottomLimit)
                return FinancialChartPlacedTradeMarker(
                    side: .sell,
                    anchorPoint: CGPoint(x: candleX, y: anchorY),
                    badgeCenter: CGPoint(x: candleClampedX, y: badgeY),
                    isBelowAnchor: false,
                    clusterCount: cluster.clusterCount
                )
            }
        }
    }

    private static func interpolatedCurvePrice(
        atX targetX: Double,
        in displayPoints: [FinancialChartPoint],
        fallback: Double
    ) -> Double {
        guard !displayPoints.isEmpty else {
            return fallback
        }
        if targetX <= displayPoints[0].x {
            return displayPoints[0].close
        }
        if let last = displayPoints.last, targetX >= last.x {
            return last.close
        }

        var low = 0
        var high = displayPoints.count - 1
        while low < high {
            let mid = (low + high) / 2
            if displayPoints[mid].x < targetX {
                low = mid + 1
            } else {
                high = mid
            }
        }

        let right = displayPoints[low]
        if low == 0 || right.x == targetX {
            return right.close
        }
        let left = displayPoints[low - 1]
        let span = right.x - left.x
        guard span > 1e-9 else {
            return right.close
        }
        let t = min(max((targetX - left.x) / span, 0), 1)
        return left.close + (right.close - left.close) * t
    }

    private static func nearestPoint(
        atX targetX: Double,
        in displayPoints: [FinancialChartPoint]
    ) -> FinancialChartPoint? {
        guard let index = FinancialChartDownsampler.nearestIndex(in: displayPoints, toX: targetX) else {
            return nil
        }
        return displayPoints[index]
    }
}
