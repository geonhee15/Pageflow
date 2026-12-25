import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// 문맥 속 의미. 기기 안에서 도는 모델만 쓰므로 책 내용이 밖으로 나가지 않는다.
struct Explanation: Codable, Equatable {
    struct Example: Codable, Equatable { var sentence: String; var translation: String }
    var meaning: String
    var nuance: String
    var examples: [Example]
}

enum Explainer {
    enum Failure: LocalizedError {
        case unavailable(String), badAnswer
        var errorDescription: String? {
            switch self {
            case .unavailable(let why): why
            case .badAnswer: "답을 이해하지 못했어요. 다시 시도해 주세요."
            }
        }
    }

    static let guide = """
    당신은 책 읽는 사람 곁의 친절한 사전 편찬자입니다. 표현과 그것이 쓰인 문장을 받아, 그 문장에서의 뜻을 쉬운 한국어로 설명합니다.
    meaning: 이 문장에서의 뜻을 한두 문장으로. nuance: 말맛, 쓰임새, 어원 가운데 도움이 되는 것 한 문장. \
    examples: 표현과 같은 언어로 새로 지은 자연스러운 예문 2개. 표현이 한국어가 아니면 translation에 한국어 번역을, 한국어면 빈 문자열을 넣습니다.
    """

    static func prompt(_ term: String, _ context: String) -> String {
        let examples = term.isMostlyLatin
            ? "sentence는 반드시 영어(표현과 같은 언어)로 쓰고 '\(term)'을 넣으세요. translation은 그 문장의 한국어 번역입니다."
            : "sentence는 반드시 한국어로 쓰고 '\(term)'을 넣으세요. translation은 빈 문자열입니다."
        return "표현: \(term)\n문장: \(context)\n\nmeaning과 nuance는 한국어로만 쓰세요. \(examples)"
    }

    static func explain(_ term: String, context: String, provider: AIProvider, model: String) async throws -> Explanation {
        var answer = switch provider {
        case .off: throw Failure.unavailable("문맥 풀이가 꺼져 있어요.")
        case .apple: try await apple(term, context)
        case .ollama: try await Ollama.explain(term, context, model: model)
        }
        // 작은 모델은 예문의 언어를 자주 헷갈린다. 표현과 다른 글자로 쓴 예문은 보여 주지 않는다.
        answer.examples.removeAll { $0.sentence.isMostlyLatin != term.isMostlyLatin || $0.sentence.count <= term.count }
        return answer
    }

    /// 쓸 수 없을 때 그 까닭. 쓸 수 있으면 nil.
    static func problem(_ provider: AIProvider) -> String? {
        switch provider {
        case .off: return "꺼져 있음"
        case .ollama: return nil
        case .apple:
            #if canImport(FoundationModels)
            if #available(macOS 26, *) {
                switch SystemLanguageModel.default.availability {
                case .available: return nil
                case .unavailable(.appleIntelligenceNotEnabled): return "시스템 설정에서 Apple Intelligence를 켜면 쓸 수 있어요."
                case .unavailable(.modelNotReady): return "Apple Intelligence 모델을 내려받는 중이에요."
                case .unavailable: return "이 맥은 Apple Intelligence를 지원하지 않아요."
                }
            }
            #endif
            return "macOS 26 이상에서 쓸 수 있어요."
        }
    }

    private static func apple(_ term: String, _ context: String) async throws -> Explanation {
        if let why = problem(.apple) { throw Failure.unavailable(why) }
        #if canImport(FoundationModels)
        if #available(macOS 26, *) {
            let string = DynamicGenerationSchema(type: String.self)
            let example = DynamicGenerationSchema(name: "Example", properties: [
                .init(name: "sentence", schema: string), .init(name: "translation", schema: string),
            ])
            let root = DynamicGenerationSchema(name: "Explanation", properties: [
                .init(name: "meaning", schema: string), .init(name: "nuance", schema: string),
                .init(name: "examples", schema: DynamicGenerationSchema(arrayOf: example, minimumElements: 2, maximumElements: 2)),
            ])
            let schema = try GenerationSchema(root: root, dependencies: [])
            let session = LanguageModelSession(instructions: guide)
            let answer = try await session.respond(to: prompt(term, context), schema: schema).content
            return Explanation(
                meaning: try answer.value(String.self, forProperty: "meaning"),
                nuance: try answer.value(String.self, forProperty: "nuance"),
                examples: try answer.value([GeneratedContent].self, forProperty: "examples").map {
                    .init(sentence: try $0.value(String.self, forProperty: "sentence"), translation: try $0.value(String.self, forProperty: "translation"))
                })
        }
        #endif
        throw Failure.unavailable("macOS 26 이상에서 쓸 수 있어요.")
    }
}

/// 이 맥에서 도는 Ollama 서버(127.0.0.1)와만 이야기한다.
enum Ollama {
    private static let base = URL(string: "http://127.0.0.1:11434")!

    static func models() async -> [String] {
        struct Tags: Decodable { struct M: Decodable { let name: String }; let models: [M] }
        var req = URLRequest(url: base.appendingPathComponent("api/tags"))
        req.timeoutInterval = 2
        guard let (data, _) = try? await URLSession.shared.data(for: req) else { return [] }
        // 이름에 cloud가 붙은 모델은 바깥 서버에서 돈다. 책 내용이 맥을 떠나지 않도록 뺀다.
        return ((try? JSONDecoder().decode(Tags.self, from: data))?.models.map(\.name) ?? []).filter { !$0.contains("embed") && !$0.contains("cloud") }
    }

    static func explain(_ term: String, _ context: String, model: String) async throws -> Explanation {
        var name = model
        if name.isEmpty { name = await models().first ?? "" }
        guard !name.isEmpty else { throw Explainer.Failure.unavailable("Ollama가 켜져 있지 않거나 받은 모델이 없어요.") }
        let string = ["type": "string"]
        let schema: [String: Any] = [
            "type": "object", "required": ["meaning", "nuance", "examples"],
            "properties": ["meaning": string, "nuance": string, "examples": [
                "type": "array", "minItems": 2, "maxItems": 2,
                "items": ["type": "object", "required": ["sentence", "translation"], "properties": ["sentence": string, "translation": string]],
            ] as [String: Any]] as [String: Any],
        ]
        var req = URLRequest(url: base.appendingPathComponent("api/chat"))
        req.httpMethod = "POST"
        req.timeoutInterval = 120
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: [
            "model": name, "stream": false, "format": schema, "think": false, "options": ["temperature": 0.3],
            "messages": [["role": "system", "content": Explainer.guide], ["role": "user", "content": Explainer.prompt(term, context)]],
        ] as [String: Any])
        let data: Data
        do { data = try await URLSession.shared.data(for: req).0 } catch is CancellationError { throw CancellationError() } catch {
            throw Explainer.Failure.unavailable("Ollama에 연결하지 못했어요. 앱이 켜져 있는지 확인해 주세요.")
        }
        struct Reply: Decodable { struct M: Decodable { let content: String }; let message: M?; let error: String? }
        let reply = try JSONDecoder().decode(Reply.self, from: data)
        if let e = reply.error { throw Explainer.Failure.unavailable("Ollama: \(e)") }
        guard let text = reply.message?.content, let out = try? JSONDecoder().decode(Explanation.self, from: Data(text.utf8)) else { throw Explainer.Failure.badAnswer }
        return out
    }
}
