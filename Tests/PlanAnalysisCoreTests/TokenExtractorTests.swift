import Foundation
import Testing
@testable import PlanAnalysisCore

@Suite
struct TokenExtractorTests {
    @Test
    func claudeAssistantUsageWithCache1hAndDedupKey() {
        let line = #"{"type":"assistant","timestamp":"2026-08-09T07:41:12.813Z","message":{"id":"msg_123","model":"claude-sonnet-4-6","usage":{"input_tokens":10,"output_tokens":3,"cache_read_input_tokens":5,"cache_creation_input_tokens":20,"cache_creation":{"ephemeral_1h_input_tokens":8}}}}"#
        let deltas = TokenExtractor.deltas(fromJSONLine: line, provider: .claude)
        #expect(deltas.count == 1)
        #expect(deltas[0].input == 10)
        #expect(deltas[0].output == 3)
        #expect(deltas[0].cacheRead == 5)
        #expect(deltas[0].cacheCreate == 20)
        #expect(deltas[0].cacheCreate1h == 8)
        #expect(deltas[0].billedCacheCreate5m == 12)
        #expect(deltas[0].model == "claude-sonnet-4-6")
        #expect(deltas[0].dedupKey == "claude:msg_123")
    }

    @Test
    func claudeSyntheticZeroTokenIgnored() {
        let line = #"{"type":"assistant","timestamp":"2026-08-09T07:41:12.813Z","message":{"id":"msg_syn","model":"<synthetic>","usage":{"input_tokens":0,"output_tokens":0,"cache_read_input_tokens":0,"cache_creation_input_tokens":0}}}"#
        #expect(TokenExtractor.deltas(fromJSONLine: line, provider: .claude).isEmpty)
    }

    @Test
    func missingOrInvalidTimestampIsDropped() {
        let missing = #"{"type":"assistant","message":{"id":"msg_no_ts","model":"claude-sonnet-4-6","usage":{"input_tokens":10,"output_tokens":3}}}"#
        let invalid = #"{"type":"assistant","timestamp":"not-a-date","message":{"id":"msg_bad_ts","model":"claude-sonnet-4-6","usage":{"input_tokens":10,"output_tokens":3}}}"#
        #expect(TokenExtractor.deltas(fromJSONLine: missing, provider: .claude).isEmpty)
        #expect(TokenExtractor.deltas(fromJSONLine: invalid, provider: .claude).isEmpty)
    }

    @Test
    func claudeUserIgnored() {
        let line = #"{"type":"user","message":{"usage":{"input_tokens":99}}}"#
        #expect(TokenExtractor.deltas(fromJSONLine: line, provider: .claude).isEmpty)
        #expect(TokenExtractor.maybeRelevant(Data(line.utf8), provider: .claude) == false)
    }

    @Test
    func maybeRelevantSkipsTranscriptNoise() {
        let noise = Data(#"{"type":"event_msg","payload":{"type":"agent_message"}}"#.utf8)
        #expect(TokenExtractor.maybeRelevant(noise, provider: .codex) == false)
        let usage = Data(#"{"type":"event_msg","payload":{"type":"token_count"}}"#.utf8)
        #expect(TokenExtractor.maybeRelevant(usage, provider: .codex) == true)
    }

    @Test
    func codexSubtractsCachedAndDoesNotDoubleCountReasoning() {
        // OpenAI input_tokens (40) includes cached_input_tokens (12) -> non-cached input = 28.
        // OpenAI output_tokens (7) includes reasoning_output_tokens (3) -> output stays 7, reasoningOutput = 3.
        let line = #"{"timestamp":"2026-07-20T14:54:21.030Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":1000,"output_tokens":50,"cached_input_tokens":800},"last_token_usage":{"input_tokens":40,"output_tokens":7,"reasoning_output_tokens":3,"cached_input_tokens":12}}}}"#
        let deltas = TokenExtractor.deltas(fromJSONLine: line, provider: .codex)
        #expect(deltas.count == 1)
        #expect(deltas[0].input == 28)
        #expect(deltas[0].output == 7)
        #expect(deltas[0].reasoningOutput == 3)
        #expect(deltas[0].cacheRead == 12)
        #expect(deltas[0].total == 47)
    }

    @Test
    func codexSuppressesDuplicateTotalAndComputesFallbackDiff() {
        let prev = CodexTotalUsage(input: 1000, output: 50, cacheRead: 800, reasoningOutput: 10)
        let dupLine = #"{"timestamp":"2026-07-20T14:54:21.030Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":1000,"output_tokens":50,"cached_input_tokens":800,"reasoning_output_tokens":10},"last_token_usage":{"input_tokens":40,"output_tokens":7,"reasoning_output_tokens":3,"cached_input_tokens":12}}}}"#
        let dupRes = TokenExtractor.codexResult(fromJSONLine: dupLine, previousTotal: prev)
        #expect(dupRes.deltas.isEmpty)
        #expect(dupRes.newTotal == prev)

        let diffLine = #"{"timestamp":"2026-07-20T14:55:21.030Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":1100,"output_tokens":70,"cached_input_tokens":860,"reasoning_output_tokens":15}}}}"#
        let diffRes = TokenExtractor.codexResult(fromJSONLine: diffLine, previousTotal: prev)
        #expect(diffRes.deltas.count == 1)
        #expect(diffRes.deltas[0].input == 40) // (1100-1000) - (860-800) = 100 - 60
        #expect(diffRes.deltas[0].cacheRead == 60)
        #expect(diffRes.deltas[0].output == 20)
        #expect(diffRes.deltas[0].reasoningOutput == 5)
    }

    @Test
    func negativeAndMalformedValuesClampedSafely() {
        let line = #"{"type":"assistant","timestamp":"2026-08-09T07:41:12.813Z","message":{"id":"msg_neg","model":"claude-sonnet-4-6","usage":{"input_tokens":-50,"output_tokens":-10,"cache_read_input_tokens":-5}}}"#
        let deltas = TokenExtractor.deltas(fromJSONLine: line, provider: .claude)
        #expect(deltas.count == 1)
        #expect(deltas[0].input == 0)
        #expect(deltas[0].output == 0)
        #expect(deltas[0].cacheRead == 0)
    }
}
