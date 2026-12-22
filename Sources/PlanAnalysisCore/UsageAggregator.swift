import Foundation

public enum UsageAggregator {
    private struct ModelAccum {
        var events = 0
        var input = 0
        var output = 0
        var cacheRead = 0
        var cacheCreate = 0
        var reasoning = 0
        var equivUsd = 0.0
        var priced = false
    }

    public static func windows(from deltas: [TokenDelta], now: Date = Date()) -> [UsageWindow] {
        WindowKind.allCases.map { kind in
            let start = now.addingTimeInterval(-seconds(kind))
            var input = 0
            var output = 0
            var cacheRead = 0
            var cacheCreate = 0
            var cacheCreate1h = 0
            var reasoning = 0
            var count = 0
            var usd = 0.0
            var unpricedTokens = 0
            var unpricedSet: Set<String> = []
            var byModel: [String: ModelAccum] = [:]

            for d in deltas where d.at >= start && d.at <= now {
                let dIn = d.billedInput
                let dOut = d.billedOutput
                let dCr = d.billedCacheRead
                let dCc = d.billedCacheCreate
                let dCc1h = d.billedCacheCreate1h
                let dReas = d.billedReasoningOutput
                let dTotal = dIn + dOut + dCr + dCc
                let rawModel = d.model?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let modelName = rawModel.isEmpty ? "unknown" : rawModel
                let isPriced = Pricing.isKnown(model: rawModel.isEmpty ? nil : rawModel)
                let dUsd = isPriced ? max(0, Pricing.costUsd(d)) : 0

                input += dIn
                output += dOut
                cacheRead += dCr
                cacheCreate += dCc
                cacheCreate1h += dCc1h
                reasoning += dReas
                count += 1
                usd += dUsd

                if !isPriced && dTotal > 0 {
                    unpricedTokens += dTotal
                    unpricedSet.insert(modelName)
                }

                var acc = byModel[modelName] ?? ModelAccum(priced: isPriced)
                acc.events += 1
                acc.input += dIn
                acc.output += dOut
                acc.cacheRead += dCr
                acc.cacheCreate += dCc
                acc.reasoning += dReas
                acc.equivUsd += dUsd
                acc.priced = isPriced
                byModel[modelName] = acc
            }

            let breakdown = byModel.map { name, acc in
                ModelUsage(
                    model: name,
                    events: acc.events,
                    inputTokens: acc.input,
                    outputTokens: acc.output,
                    cacheReadTokens: acc.cacheRead,
                    cacheCreateTokens: acc.cacheCreate,
                    reasoningTokens: acc.reasoning,
                    equivUsd: acc.equivUsd,
                    priced: acc.priced
                )
            }.sorted {
                if $0.equivUsd != $1.equivUsd { return $0.equivUsd > $1.equivUsd }
                if $0.totalTokens != $1.totalTokens { return $0.totalTokens > $1.totalTokens }
                return $0.model < $1.model
            }

            return UsageWindow(
                kind: kind,
                inputTokens: input,
                outputTokens: output,
                cacheReadTokens: cacheRead,
                cacheCreateTokens: cacheCreate,
                reasoningTokens: reasoning,
                cacheCreate1hTokens: cacheCreate1h,
                unpricedTokens: unpricedTokens,
                unpricedModels: unpricedSet.sorted(),
                modelBreakdown: breakdown,
                eventCount: count,
                equivUsd: max(0, usd.isFinite ? usd : 0)
            )
        }
    }

    public static func recommend(
        provider: ProviderID,
        planId: String,
        planLabel: String,
        monthlyPriceUsd: Double?,
        coverage: CoverageStatus,
        monthWindow month: UsageWindow
    ) -> PlanRecommendation {
        let effectiveLabel = planLabel.isEmpty ? (planId.isEmpty ? "Unknown plan" : planId) : planLabel
        let effectivePrice = monthlyPriceUsd ?? PlanCatalog.monthlyPriceUsd(for: planId)

        if coverage == .planOnly || coverage == .unmeasured {
            return PlanRecommendation(
                action: "unknown",
                currentPlanId: planId,
                currentPlanLabel: effectiveLabel,
                currentMonthlyPriceUsd: effectivePrice,
                monthlySavingsUsd: 0,
                roiMultiplier: nil,
                reason: "Local token spend is not measured for \(provider.rawValue); plan detected only."
            )
        }

        guard let currentPrice = effectivePrice, currentPrice > 0 else {
            return PlanRecommendation(
                action: "unknown",
                currentPlanId: planId,
                currentPlanLabel: effectiveLabel,
                currentMonthlyPriceUsd: effectivePrice,
                monthlySavingsUsd: 0,
                roiMultiplier: nil,
                reason: "Plan price unknown or custom; cannot compute ROI."
            )
        }

        let roi = month.equivUsd / currentPrice

        if month.totalTokens > 0 && month.pricedCoverageRatio < 0.5 {
            let pct = Int((month.pricedCoverageRatio * 100).rounded())
            return PlanRecommendation(
                action: "unknown",
                currentPlanId: planId,
                currentPlanLabel: effectiveLabel,
                currentMonthlyPriceUsd: currentPrice,
                monthlySavingsUsd: 0,
                roiMultiplier: roi,
                reason: "Only \(pct)% of tokens match known API prices; verdict withheld."
            )
        }

        let isTeam = planId.contains("team") || planId.contains("business") || planId.contains("enterprise")
        let candidates = PlanCatalog.activePlans(for: provider)
            .compactMap { info -> (PlanInfo, Double)? in
                guard let price = info.monthlyPriceUsd, price > 0, price < currentPrice else { return nil }
                let candidateIsTeam = info.id.contains("team") || info.id.contains("business") || info.id.contains("enterprise")
                if isTeam != candidateIsTeam { return nil }
                return (info, price)
            }
            .sorted { $0.1 < $1.1 }

        // Clearly under-utilizing the plan (< 0.8x API-equivalent value in 30d).
        if roi < 0.8 {
            if month.equivUsd < 1.0, let lowest = candidates.first {
                return PlanRecommendation(
                    action: "downgrade",
                    currentPlanId: planId,
                    currentPlanLabel: effectiveLabel,
                    currentMonthlyPriceUsd: currentPrice,
                    recommendedPlanId: lowest.0.id,
                    recommendedPlanLabel: lowest.0.label,
                    recommendedMonthlyPriceUsd: lowest.1,
                    monthlySavingsUsd: max(0, currentPrice - lowest.1),
                    roiMultiplier: roi,
                    reason: String(format: "$%.2f API equiv vs $%.0f/mo (%.2fx); downgrade or switch to API PAYG.", month.equivUsd, currentPrice, roi)
                )
            }
            if let bestLower = candidates.first(where: { $0.1 >= month.equivUsd * 0.5 }) ?? candidates.first {
                if month.equivUsd < bestLower.1 * 0.60 {
                    return PlanRecommendation(
                        action: "api_payg",
                        currentPlanId: planId,
                        currentPlanLabel: effectiveLabel,
                        currentMonthlyPriceUsd: currentPrice,
                        recommendedPlanId: nil,
                        recommendedPlanLabel: "API PAYG",
                        recommendedMonthlyPriceUsd: month.equivUsd,
                        monthlySavingsUsd: max(0, currentPrice - month.equivUsd),
                        roiMultiplier: roi,
                        reason: String(format: "$%.2f API equiv vs $%.0f/mo (%.2fx); API PAYG saves ~$%.0f/mo.", month.equivUsd, currentPrice, roi, max(0, currentPrice - month.equivUsd))
                    )
                }
                return PlanRecommendation(
                    action: "downgrade",
                    currentPlanId: planId,
                    currentPlanLabel: effectiveLabel,
                    currentMonthlyPriceUsd: currentPrice,
                    recommendedPlanId: bestLower.0.id,
                    recommendedPlanLabel: bestLower.0.label,
                    recommendedMonthlyPriceUsd: bestLower.1,
                    monthlySavingsUsd: max(0, currentPrice - bestLower.1),
                    roiMultiplier: roi,
                    reason: String(format: "$%.2f API equiv vs $%.0f/mo (%.2fx); %@ saves $%.0f/mo.", month.equivUsd, currentPrice, roi, bestLower.0.label, currentPrice - bestLower.1)
                )
            }
            return PlanRecommendation(
                action: "api_payg",
                currentPlanId: planId,
                currentPlanLabel: effectiveLabel,
                currentMonthlyPriceUsd: currentPrice,
                recommendedPlanId: nil,
                recommendedPlanLabel: "API PAYG",
                recommendedMonthlyPriceUsd: month.equivUsd,
                monthlySavingsUsd: max(0, currentPrice - month.equivUsd),
                roiMultiplier: roi,
                reason: String(format: "$%.2f API equiv vs $%.0f/mo (%.2fx); API PAYG saves ~$%.0f/mo.", month.equivUsd, currentPrice, roi, max(0, currentPrice - month.equivUsd))
            )
        }

        // Check whether a heavy user on a lower tier may benefit from a higher tier.
        let higherCandidates = PlanCatalog.activePlans(for: provider)
            .compactMap { info -> (PlanInfo, Double)? in
                guard let price = info.monthlyPriceUsd, price > currentPrice else { return nil }
                let candidateIsTeam = info.id.contains("team") || info.id.contains("business") || info.id.contains("enterprise")
                if isTeam != candidateIsTeam { return nil }
                return (info, price)
            }
            .sorted { $0.1 < $1.1 }

        if roi >= 8.0, let nextUp = higherCandidates.first {
            return PlanRecommendation(
                action: "keep",
                currentPlanId: planId,
                currentPlanLabel: effectiveLabel,
                currentMonthlyPriceUsd: currentPrice,
                recommendedPlanId: planId,
                recommendedPlanLabel: effectiveLabel,
                recommendedMonthlyPriceUsd: currentPrice,
                monthlySavingsUsd: 0,
                roiMultiplier: roi,
                reason: String(format: "Strong %.1fx value ($%.0f equiv vs $%.0f/mo). Consider %@ only if hitting rate limits.", roi, month.equivUsd, currentPrice, nextUp.0.label)
            )
        }

        return PlanRecommendation(
            action: "keep",
            currentPlanId: planId,
            currentPlanLabel: effectiveLabel,
            currentMonthlyPriceUsd: currentPrice,
            recommendedPlanId: planId,
            recommendedPlanLabel: effectiveLabel,
            recommendedMonthlyPriceUsd: currentPrice,
            monthlySavingsUsd: 0,
            roiMultiplier: roi,
            reason: String(format: "Good value at %.2fx ($%.0f API equiv vs $%.0f/mo).", roi, month.equivUsd, currentPrice)
        )
    }

    private static func seconds(_ kind: WindowKind) -> TimeInterval {
        switch kind {
        case .hours5: return 5 * 3600
        case .week: return 7 * 24 * 3600
        case .month: return 30 * 24 * 3600
        }
    }
}
