import XCTest
@testable import DashCore

/// The names of models on the Usage page.
final class ModelNamesTests: XCTestCase {
    func testNamesAreAsPeopleWriteThem() {
        let all = [
            ("claude-opus-5-6", "Opus 5.6"), ("claude-opus-5", "Opus 5"), ("claude-haiku-4-5-20251001", "Haiku 4.5"), ("claude-opus-5-5[1m]", "Opus 5.5 \u{00B7} 1M"), ("claude-fable-5-2", "Fable 5.2"),
            ("claude-4.6-opus-high-thinking", "Opus 4.6 high thinking"), ("claude-opus-4-7-thinking-xhigh", "Opus 4.7 extra high thinking"), ("claude-4.5-haiku-thinking", "Haiku 4.5 thinking"), ("claude-opus-5-5-medium", "Opus 5.5 medium"),
            ("claude-opus-5-6-max", "Opus 5.6 max"), ("us.anthropic.claude-opus-5-5-20260801-v1:0", "Opus 5.5"), ("anthropic/claude-sonnet-5-5", "Sonnet 5.5"),
            ("gpt-6-luna-low", "GPT-6 Luna low"), ("gpt-6-luna", "GPT-6 Luna"), ("gpt-6.3-astra", "GPT-6.3 Astra"), ("gpt-5.3-codex-high", "GPT-5.3 Codex high"), ("gpt-5.1-codex-max", "GPT-5.1 Codex Max"), ("gpt-5.5", "GPT-5.5"), ("gpt-5-mini", "GPT-5 mini"),
            ("gpt-4o", "GPT-4o"), ("gpt-5-2025-08-07", "GPT-5"), ("gpt-oss-120b", "GPT-OSS 120B"), ("o3", "o3"), ("openai/o4-mini", "o4 mini"), ("codex-auto-review", "Codex Auto Review"),
            ("composer-2.5", "Composer 2.5"), ("composer-2.5-fast", "Composer 2.5 fast"), ("composer-1", "Composer 1"),
            ("grok-4.7-medium", "Grok 4.7 medium"), ("grok-4.7-xhigh-fast", "Grok 4.7 extra high fast"), ("cursor-grok-4.5-high", "Grok 4.5 high"), ("grok-bot-default", "Grok Bot"),
            ("gemini-3.1-pro", "Gemini 3.1 Pro"), ("gemini-3.1-pro-preview", "Gemini 3.1 Pro preview"), ("gemini-2.5-flash", "Gemini 2.5 Flash"),
            ("kimi-k3-high", "Kimi K3 high"), ("qwen3-coder", "Qwen3 Coder"), ("qwen/qwen3-coder-480b-a35b", "Qwen3 Coder 480B A35B"), ("glm-4.6", "GLM-4.6"), ("deepseek-v3.2", "DeepSeek V3.2"),
        ]
        for (id, name) in all { XCTAssertEqual(ModelNames.name(id), name, id) }
    }

    func testAnUnknownNameIsSpelledOutAndNeverEmpty() {
        XCTAssertEqual(ModelNames.name("some-model"), "Some Model"); XCTAssertEqual(ModelNames.name("x"), "X"); XCTAssertEqual(ModelNames.name("My_Own-thing-2"), "My Own Thing 2")
        XCTAssertEqual(ModelNames.name("llama3:8b"), "Llama3 8B"); XCTAssertEqual(ModelNames.name("high"), "High", "a word of its own is a name")
        XCTAssertEqual(ModelNames.name("default", isCursor: true), "Auto"); XCTAssertEqual(ModelNames.name("default"), "Default model")
        for id in ["", "  ", "unknown"] { XCTAssertEqual(ModelNames.name(id), "Model not given") }
        for id in ["-", "---", "20251001", "/", "[1m]", "claude", "0"] { XCTAssertFalse(ModelNames.name(id).trimmingCharacters(in: .whitespaces).isEmpty, id) }
    }

    func testTwoThatCostDifferentlyKeepTwoNames() {
        let ids = ["gpt-6-luna", "gpt-6-luna-low", "gpt-6-luna-medium", "gpt-6-luna-fast", "gpt-6-luna-low-fast", "composer-2.5", "composer-2.5-fast", "claude-opus-5-5", "claude-opus-5-5-high", "claude-opus-5-5[1m]"]
        XCTAssertEqual(Set(ids.map { ModelNames.name($0) }).count, ids.count)
    }

    /// A year of use asks for the same few names thousands of times.
    func testANameIsWorkedOutOnce() {
        let before = ModelNames.known
        for _ in 0..<50 { XCTAssertEqual(ModelNames.name("claude-opus-9-9-once"), "Opus 9.9 Once") }
        XCTAssertEqual(ModelNames.known, before + 1)
        XCTAssertEqual(ModelNames.name("default"), "Default model"); XCTAssertEqual(ModelNames.name("default", isCursor: true), "Auto", "the same id in two tools is two names")
    }
}
