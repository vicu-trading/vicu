import Foundation
import Testing
@testable import vicu

struct VicuAssistantTests {
    private func frame(_ json: String, flags: UInt8 = 0) -> Data {
        var data = ConnectStreamCodec.envelope(Data(json.utf8))
        data[0] = flags
        return data
    }

    @Test
    func envelopePrefixesFlagsAndBigEndianLength() {
        let payload = Data(repeating: 0x41, count: 300)
        let data = ConnectStreamCodec.envelope(payload)
        #expect(Array(data.prefix(5)) == [0, 0, 0, 1, 44])
        #expect(data.dropFirst(5) == payload)
    }

    @Test
    func decoderReassemblesFramesFedOneByteAtATime() throws {
        let stream = frame(#"{"delta":{"text":"你好"}}"#) + frame("{}") + frame(#"{"metadata":{}}"#, flags: 2)
        var decoder = ConnectStreamCodec.Decoder()
        var frames: [ConnectStreamCodec.Frame] = []
        for byte in stream {
            if let frame = try decoder.push(byte) {
                frames.append(frame)
            }
        }
        #expect(frames.count == 3)
        #expect(String(decoding: frames[0].payload, as: UTF8.self) == #"{"delta":{"text":"你好"}}"#)
        #expect(frames[0].isEndOfStream == false)
        #expect(frames[1].payload == Data("{}".utf8))
        #expect(frames[2].isEndOfStream)
        #expect(ConnectStreamCodec.endOfStreamError(frames[2].payload) == nil)
    }

    @Test
    func decoderRejectsCompressedAndOversizedFrames() {
        var compressed = ConnectStreamCodec.Decoder()
        #expect(throws: ConnectStreamCodec.CodecError.compressedFrame) {
            for byte in [UInt8(1), 0, 0, 0, 1] {
                _ = try compressed.push(byte)
            }
        }
        var oversized = ConnectStreamCodec.Decoder()
        #expect(throws: ConnectStreamCodec.CodecError.frameTooLarge) {
            for byte in [UInt8(0), 0x7F, 0xFF, 0xFF, 0xFF] {
                _ = try oversized.push(byte)
            }
        }
    }

    @Test
    func endOfStreamErrorBecomesAnAssistantReason() throws {
        let payload = Data("""
        {"error":{"code":"resource_exhausted","message":"no requests left today","details":[
          {"type":"google.rpc.ErrorInfo","value":"","debug":{"reason":"DAILY_LIMIT_REACHED","domain":"vicu.assistant","metadata":{"resets_at":"2026-12-09T05:00:00Z"}}}
        ]}}
        """.utf8)
        let body = try #require(ConnectStreamCodec.endOfStreamError(payload))
        let status = ConnectStreamCodec.httpStatus(forErrorBody: body)
        #expect(status == 429)

        let error = VicuConnectTransport.makeConnectError(statusCode: status, data: body)
        #expect(error.assistantReason == .dailyLimitReached)
        guard case .connectError(_, let code, _, _, let metadata) = error else {
            Issue.record("expected a connect error")
            return
        }
        #expect(code == "resource_exhausted")
        #expect(metadata["resets_at"] == "2026-12-09T05:00:00Z")
    }

    @Test
    func errorDetailsFromOtherIssuersAreIgnored() {
        let body = Data("""
        {"code":"unavailable","message":"x","details":[
          {"type":"google.rpc.ErrorInfo","value":"","debug":{"reason":"ASSISTANT_PAUSED","domain":"example.com"}}
        ]}
        """.utf8)
        #expect(VicuConnectTransport.makeConnectError(statusCode: 503, data: body).assistantReason == nil)
    }

    private func json(_ value: some Encodable) throws -> [String: Any] {
        let data = try JSONEncoder().encode(value)
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    @Test
    func taskRequestEncodesScopeAsAnEmptyMessageAndOmitsAbsentFields() throws {
        let request = AssistantAnswerRequest(
            scope: .market,
            input: .task(AssistantLaunch.marketRotationTask),
            conversationID: nil,
            account: nil,
            locale: Locale(identifier: "zh-Hans")
        )
        let object = try json(StreamAnswerRequestDTO(request))
        #expect((object["scope"] as? [String: Any])?["market"] as? [String: Any] != nil)
        #expect(object["task"] as? String == "ASSISTANT_TASK_MARKET_ROTATION")
        #expect(object["locale"] as? String == "zh")
        #expect(object["conversationId"] == nil)
        #expect(object["account"] == nil)
        #expect(object["question"] == nil)
    }

    @Test
    func followupRequestCarriesConversationAndAccount() throws {
        let request = AssistantAnswerRequest(
            scope: .theme(slug: "AI-Chips", name: "AI 芯片"),
            input: .followup(id: "f2"),
            conversationID: "c-1",
            account: VicuAccountTargetDTO(environment: .live, identityID: "id-9"),
            locale: Locale(identifier: "en_US")
        )
        let object = try json(StreamAnswerRequestDTO(request))
        #expect((object["scope"] as? [String: Any])?["theme"] as? [String: String] == ["slug": "ai-chips"])
        #expect(object["followupId"] as? String == "f2")
        #expect(object["conversationId"] as? String == "c-1")
        #expect((object["account"] as? [String: Any])?["env"] as? String == "ACCOUNT_ENV_LIVE")
        #expect(object["locale"] as? String == "en")
        #expect(object["task"] == nil)
    }

    private func event(_ json: String) -> AssistantEvent? {
        VicuAssistantClient.decodeEvent(Data(json.utf8))
    }

    @Test
    func eventsDecodeFromProtoJSON() {
        #expect(event(#"{"context":{"sources":["ASSISTANT_CONTEXT_SOURCE_FLOWS","ASSISTANT_CONTEXT_SOURCE_FROM_THE_FUTURE","ASSISTANT_CONTEXT_SOURCE_POSITIONS"],"asOf":"2026-12-08T21:30:00Z","conversationId":"c-1"}}"#)
            == .context(AssistantContext(
                sources: [.flows, .positions],
                asOf: Date(timeIntervalSince1970: 1_796_765_400),
                conversationID: "c-1"
            )))
        #expect(event(###"{"delta":{"text":"## 结论\n"}}"###) == .delta("## 结论\n"))
        #expect(event(#"{"followups":{"items":[{"id":"f1","text":"哪些成分股跌得最多？"},{"id":"","text":"x"}]}}"#)
            == .followups([AssistantFollowup(id: "f1", text: "哪些成分股跌得最多？")]))
        #expect(event(#"{"done":{"outcome":"ASSISTANT_OUTCOME_REFUSED"}}"#)
            == .done(AssistantDone(outcome: .refused, remainingToday: 0, isFreeQuestionAllowed: false)))
        #expect(event(#"{"done":{"outcome":"ASSISTANT_OUTCOME_COMPLETED","remainingToday":98,"freeQuestionAllowed":true}}"#)
            == .done(AssistantDone(outcome: .completed, remainingToday: 98, isFreeQuestionAllowed: true)))
        #expect(event(#"{"keepalive":{}}"#) == nil)
        #expect(event(#"{"somethingNew":{"x":1}}"#) == nil)
    }

    @Test
    func blockRowsKeepExactDecimalsAndZeroValues() throws {
        let decoded = event("""
        {"block":{"id":"positions","rows":[
          {"label":"电动车","themeSlug":"ev","netInflow":545200000},
          {"label":"NVDA","detail":"Nvidia","symbol":"nvda","changePercent":0},
          {"label":"持仓市值","amount":"1350.10"},
          {"label":"未实现盈亏","unrealizedPl":"-145.05"},
          {"label":"占持仓比例","weightPercent":12.3},
          {"label":"20 日均线","price":118.42},
          {"label":"NVIDIA files Form NT 10-Q","detail":"benzinga","url":"https://example.com/a"},
          {"label":"","symbol":"X"},
          {"label":"bad link","url":"javascript:alert(1)"}
        ]}}
        """)
        guard case .block(let block) = decoded else {
            Issue.record("expected a block")
            return
        }
        #expect(block.id == "positions")
        #expect(block.rows.count == 8)
        #expect(block.rows[0].target == .theme(slug: "ev"))
        #expect(block.rows[0].value == .netInflow(545_200_000))
        #expect(block.rows[1].target == .symbol("NVDA"))
        #expect(block.rows[1].value == .changePercent(0))
        #expect(block.rows[2].value == .amount(try #require(Decimal(string: "1350.10"))))
        #expect(block.rows[3].value == .unrealizedPL(try #require(Decimal(string: "-145.05"))))
        #expect(block.rows[4].value == .weightPercent(12.3))
        #expect(block.rows[5].value == .price(118.42))
        #expect(block.rows[6].target == .url(try #require(URL(string: "https://example.com/a"))))
        #expect(block.rows[6].value == nil)
        #expect(block.rows[7].target == nil)
    }

    @Test
    func configDecodesWithDefaultsForOmittedFields() throws {
        let off = try JSONDecoder().decode(GetAssistantConfigResponseDTO.self, from: Data("{}".utf8)).toDomain()
        #expect(off.isEnabled == false)
        #expect(off.tasks.isEmpty)

        let on = try JSONDecoder().decode(GetAssistantConfigResponseDTO.self, from: Data("""
        {"enabled":true,"freeQuestionAllowed":true,"remainingToday":100,"resetsAt":"2026-12-09T05:00:00Z","maxQuestionChars":200,
         "tasks":[{"task":"ASSISTANT_TASK_MARKET_ROTATION","title":"深入解读今日轮动"},{"task":"","title":"x"}]}
        """.utf8)).toDomain()
        #expect(on.isEnabled && on.isFreeQuestionAllowed)
        #expect(on.remainingToday == 100)
        #expect(on.maxQuestionCharacters == 200)
        #expect(on.tasks == [AssistantTaskOption(task: "ASSISTANT_TASK_MARKET_ROTATION", title: "深入解读今日轮动")])
    }

    @Test
    func answerSplitsIntoHeadingsParagraphsAndBlocksAsTextStreamsIn() {
        var answer = AssistantAnswer()
        answer.append(text: "## 结")
        #expect(answer.parts == [.heading(id: 0, text: "结")])

        answer.append(text: "论\n今天是板块内部再平衡。\n\n资金转向电动车。\n")
        answer.append(block: AssistantBlock(id: "flows", rows: [
            AssistantRow(id: 0, label: "电动车", detail: "", target: .theme(slug: "ev"), value: .netInflow(1))
        ]))
        answer.append(block: AssistantBlock(id: "empty", rows: []))
        answer.append(text: "\n\n## 接下来关注\n12 月 10 日听证。")

        let parts = answer.parts
        #expect(parts.count == 6)
        #expect(parts[0] == .heading(id: 0, text: "结论"))
        #expect(parts[1] == .paragraph(id: 1, text: "今天是板块内部再平衡。"))
        #expect(parts[2] == .paragraph(id: 2, text: "资金转向电动车。"))
        if case .block(_, let block) = parts[3] {
            #expect(block.id == "flows")
        } else {
            Issue.record("expected the flows block")
        }
        #expect(parts[4] == .heading(id: 4, text: "接下来关注"))
        #expect(parts[5] == .paragraph(id: 5, text: "12 月 10 日听证。"))
        #expect(answer.plainText == "结论\n今天是板块内部再平衡。\n\n资金转向电动车。\n\n接下来关注\n12 月 10 日听证。")
    }

    private final class FakeService: VicuAssistantServicing, @unchecked Sendable {
        var config = AssistantConfig(
            isEnabled: true,
            isFreeQuestionAllowed: true,
            remainingToday: 5,
            resetsAt: nil,
            maxQuestionCharacters: 20,
            tasks: [AssistantTaskOption(task: AssistantLaunch.marketRotationTask, title: "深入解读今日轮动")]
        )
        var configError: Error?
        var events: [AssistantEvent] = []
        var streamError: Error?
        var requests: [AssistantAnswerRequest] = []
        var fetchConfigHook: (@Sendable (AssistantScope) async throws -> AssistantConfig)?
        var streamHook: (@Sendable (AssistantAnswerRequest, AsyncThrowingStream<AssistantEvent, Error>.Continuation) async -> Void)?

        func fetchConfig(scope: AssistantScope, locale: Locale) async throws -> AssistantConfig {
            if let fetchConfigHook {
                return try await fetchConfigHook(scope)
            }
            if let configError { throw configError }
            return config
        }

        func streamAnswer(_ request: AssistantAnswerRequest) -> AsyncThrowingStream<AssistantEvent, Error> {
            requests.append(request)
            if let streamHook {
                return AsyncThrowingStream { continuation in
                    let task = Task {
                        await streamHook(request, continuation)
                    }
                    continuation.onTermination = { _ in task.cancel() }
                }
            }
            let events = events
            let error = streamError
            return AsyncThrowingStream { continuation in
                for event in events {
                    continuation.yield(event)
                }
                continuation.finish(throwing: error)
            }
        }
    }

    @MainActor
    private func makeStore(
        _ service: FakeService,
        scope: AssistantScope = .market,
        account: @escaping @MainActor () -> VicuAccountTargetDTO? = {
            VicuAccountTargetDTO(provider: .alpaca, environment: .paper, identityID: "brk_test")
        }
    ) -> AssistantStore {
        AssistantStore(scope: scope, service: service, account: account, locale: { Locale(identifier: "zh-Hans") })
    }

    @MainActor
    private func settle(_ store: AssistantStore) async {
        for _ in 0..<200 where store.isStreaming || store.isLoadingConfig || (store.config == nil && store.unavailability == nil) {
            try? await Task.sleep(for: .milliseconds(5))
        }
        try? await Task.sleep(for: .milliseconds(20))
    }

    private static func refusal(_ reason: String, code: String = "failed_precondition") -> VicuServerError {
        .connectError(statusCode: 400, code: code, message: "x", reason: reason, metadata: [:])
    }

    @Test @MainActor
    func launchTaskStreamsAnAnswerAndKeepsTheConversation() async {
        let service = FakeService()
        service.events = [
            .context(AssistantContext(sources: [.flows], asOf: nil, conversationID: "c-1")),
            .delta("## 结论\n"),
            .delta("资金离开了芯片。"),
            .followups([AssistantFollowup(id: "f1", text: "哪些成分股跌得最多？")]),
            .done(AssistantDone(outcome: .completed, remainingToday: 4, isFreeQuestionAllowed: true))
        ]
        let store = makeStore(service)
        store.start(task: AssistantLaunch.marketRotationTask)
        await settle(store)

        #expect(store.turns.count == 1)
        #expect(store.turns[0].prompt == "深入解读今日轮动")
        #expect(store.turns[0].state == .done(.completed))
        #expect(store.turns[0].answer.parts.count == 2)
        #expect(store.remainingToday == 4)
        #expect(store.completedAnswers == 1)
        #expect(service.requests[0].conversationID == nil)

        store.ask(store.followups[0])
        await settle(store)
        #expect(service.requests.count == 2)
        #expect(service.requests[1].input == .followup(id: "f1"))
        #expect(service.requests[1].conversationID == "c-1")
        #expect(store.turns.count == 2)
    }

    @Test @MainActor
    func marketConversationIsClearedOnAccountChange() async {
        let service = FakeService()
        service.events = [
            .context(AssistantContext(sources: [], asOf: nil, conversationID: "c-1")),
            .delta("Market data"),
            .done(AssistantDone(outcome: .completed, remainingToday: 4, isFreeQuestionAllowed: true))
        ]
        let store = makeStore(service, scope: .market)
        store.start(task: AssistantLaunch.marketRotationTask)
        await settle(store)
        #expect(store.turns.count == 1)
        store.accountDidChange()
        await settle(store)
        #expect(store.turns.isEmpty)
        #expect(store.ask(question: "What changed?"))
        await settle(store)
        #expect(service.requests.count == 2)
        #expect(service.requests.last?.conversationID == nil)
    }

    @Test @MainActor
    func anAnswerCutOffMidwayIsKeptAndCanBeRetried() async {
        let service = FakeService()
        service.events = [
            .context(AssistantContext(sources: [], asOf: nil, conversationID: "c-1")),
            .delta("今天电动车主题的净流入主要集中在")
        ]
        service.streamError = APIClientError.transport(URLError(.networkConnectionLost))
        let store = makeStore(service)
        store.start(task: nil)
        await settle(store)
        #expect(store.ask(question: "电动车的流入有新闻支撑吗？"))
        await settle(store)

        #expect(store.turns.count == 1)
        #expect(store.turns[0].state == .interrupted)
        #expect(store.turns[0].answer.isEmpty == false)

        service.streamError = nil
        service.events.append(.done(AssistantDone(outcome: .completed, remainingToday: 3, isFreeQuestionAllowed: true)))
        store.retryLast()
        await settle(store)
        #expect(store.turns.count == 1)
        #expect(store.turns[0].state == .done(.completed))
        #expect(service.requests.count == 2)
    }

    @Test @MainActor
    func serverRefusalsBecomeNoticesWithoutAnEmptyTurn() async {
        let service = FakeService()
        let store = makeStore(service)
        store.start(task: nil)
        await settle(store)

        service.streamError = Self.refusal("FREE_QUESTION_DISABLED")
        #expect(store.ask(question: "为什么芯片在跌？"))
        await settle(store)
        #expect(store.turns.isEmpty)
        #expect(store.notice == .freeQuestionDisabled)
        #expect(store.isFreeQuestionAllowed == false)
        #expect(store.ask(question: "再问一次") == false)

        service.streamError = Self.refusal("DAILY_LIMIT_REACHED", code: "resource_exhausted")
        store.run(service.config.tasks[0])
        await settle(store)
        #expect(store.turns.isEmpty)
        #expect(store.isOutOfRequests)

        service.streamError = nil
        store.run(service.config.tasks[0])
        await settle(store)
        #expect(service.requests.count == 2)
    }

    @Test @MainActor
    func pausedAndSignedOutStatesMakeTheAssistantUnavailable() async {
        let paused = FakeService()
        paused.config = AssistantConfig(
            isEnabled: false, isFreeQuestionAllowed: true, remainingToday: 5,
            resetsAt: nil, maxQuestionCharacters: 200, tasks: []
        )
        let pausedStore = makeStore(paused)
        pausedStore.start(task: AssistantLaunch.marketRotationTask)
        await settle(pausedStore)
        #expect(pausedStore.unavailability == .turnedOff)
        #expect(paused.requests.isEmpty)

        let signedOut = FakeService()
        signedOut.configError = VicuServerError.unauthenticatedSession
        let signedOutStore = makeStore(signedOut)
        signedOutStore.start(task: nil)
        await settle(signedOutStore)
        #expect(signedOutStore.unavailability == .signInRequired)

        let failing = FakeService()
        failing.configError = APIClientError.transport(URLError(.timedOut))
        let failingStore = makeStore(failing)
        failingStore.start(task: nil)
        await settle(failingStore)
        #expect(failingStore.unavailability == .loadFailed)
        failing.configError = nil
        failingStore.reloadConfig()
        await settle(failingStore)
        #expect(failingStore.unavailability == nil)
    }

    @Test @MainActor
    func questionsLongerThanTheLimitAreNotSentAndScopeChangeClearsTheTranscript() async {
        let service = FakeService()
        service.events = [
            .context(AssistantContext(sources: [], asOf: nil, conversationID: "c-1")),
            .delta("回答。"),
            .done(AssistantDone(outcome: .completed, remainingToday: 4, isFreeQuestionAllowed: true))
        ]
        let store = makeStore(service, scope: .theme(slug: "ev", name: "电动车"))
        store.start(task: nil)
        await settle(store)

        #expect(store.ask(question: String(repeating: "问", count: 21)) == false)
        #expect(store.ask(question: "   ") == false)
        #expect(store.ask(question: "电动车今天怎么样？"))
        await settle(store)
        #expect(store.turns.count == 1)

        store.select(scope: .theme(slug: "ev", name: "Electric Vehicles"))
        #expect(store.turns.count == 1)

        store.select(scope: .portfolio)
        await settle(store)
        #expect(store.turns.isEmpty)
        store.run(service.config.tasks[0])
        await settle(store)
        #expect(service.requests.last?.scope == .portfolio)
        #expect(service.requests.last?.conversationID == nil)
    }

    @Test @MainActor
    func closeDuringConfigLoadCancelsLaunchTask() async {
        let service = FakeService()
        let started = AsyncStream.makeStream(of: Void.self)
        let release = AsyncStream.makeStream(of: Void.self)
        let fallbackConfig = service.config
        service.fetchConfigHook = { _ in
            started.continuation.yield(())
            for await _ in release.stream { break }
            try Task.checkCancellation()
            return fallbackConfig
        }
        let store = makeStore(service)
        store.start(task: AssistantLaunch.marketRotationTask)
        for await _ in started.stream { break }
        store.close()
        release.continuation.finish()
        try? await Task.sleep(for: .milliseconds(30))
        #expect(service.requests.isEmpty)
        #expect(store.isLoadingConfig == false)
    }

    @Test @MainActor
    func rapidScopeSwitchKeepsLoadingUntilLatestConfigArrives() async {
        let service = FakeService()
        let baseConfig = service.config
        let marketGate = AsyncStream.makeStream(of: Void.self)
        let portfolioGate = AsyncStream.makeStream(of: Void.self)
        service.fetchConfigHook = { scope in
            switch scope {
            case .market:
                for await _ in marketGate.stream { break }
                return baseConfig
            case .portfolio:
                for await _ in portfolioGate.stream { break }
                return AssistantConfig(
                    isEnabled: true,
                    isFreeQuestionAllowed: false,
                    remainingToday: 3,
                    resetsAt: nil,
                    maxQuestionCharacters: 200,
                    tasks: [AssistantTaskOption(task: "ASSISTANT_TASK_PORTFOLIO_TODAY", title: "今日盈亏来自哪里")]
                )
            default:
                return baseConfig
            }
        }

        let store = makeStore(service, scope: .market)
        store.start(task: nil)
        try? await Task.sleep(for: .milliseconds(10))
        store.select(scope: .portfolio)
        marketGate.continuation.finish()
        try? await Task.sleep(for: .milliseconds(25))
        #expect(store.isLoadingConfig == true)
        #expect(store.config == nil)

        portfolioGate.continuation.finish()
        await settle(store)
        #expect(store.isLoadingConfig == false)
        #expect(store.remainingToday == 3)
        #expect(store.isFreeQuestionAllowed == false)
    }

    @Test @MainActor
    func stopThenImmediateRetryKeepsNewStreamCancellableAndIgnoresLateEvents() async {
        let service = FakeService()
        let secondStarted = AsyncStream.makeStream(of: Void.self)
        let secondFinish = AsyncStream.makeStream(of: Void.self)
        let callCounter = Counter()
        service.streamHook = { _, continuation in
            let n = await callCounter.next()
            if n == 1 {
                continuation.yield(.context(AssistantContext(sources: [], asOf: nil, conversationID: "c-1")))
                continuation.yield(.delta("第一段"))
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(5))
                }
                continuation.yield(.delta("迟到片段"))
                continuation.yield(.done(AssistantDone(outcome: .completed, remainingToday: 4, isFreeQuestionAllowed: true)))
                continuation.finish(throwing: APIClientError.cancelled)
            } else {
                continuation.yield(.context(AssistantContext(sources: [], asOf: nil, conversationID: "c-2")))
                continuation.yield(.delta("重试开头"))
                secondStarted.continuation.yield(())
                for await _ in secondFinish.stream { break }
                if Task.isCancelled {
                    continuation.finish(throwing: APIClientError.cancelled)
                } else {
                    continuation.finish()
                }
            }
        }

        let store = makeStore(service)
        store.start(task: nil)
        await settle(store)
        store.run(service.config.tasks[0])
        try? await Task.sleep(for: .milliseconds(20))

        store.stop()
        #expect(store.turns.first?.state == .stopped)
        store.retryLast()
        for await _ in secondStarted.stream { break }
        try? await Task.sleep(for: .milliseconds(25))

        store.stop()
        secondFinish.continuation.finish()
        try? await Task.sleep(for: .milliseconds(25))
        #expect(store.turns.count == 1)
        #expect(store.turns[0].state == .stopped)
        #expect(!store.turns[0].answer.plainText.contains("迟到片段"))
    }

    @Test @MainActor
    func followupRetryRespectsStateAndFreeQuestionSwitch() async {
        let service = FakeService()
        service.config = AssistantConfig(
            isEnabled: true,
            isFreeQuestionAllowed: false,
            remainingToday: 5,
            resetsAt: nil,
            maxQuestionCharacters: 20,
            tasks: [AssistantTaskOption(task: AssistantLaunch.marketRotationTask, title: "深入解读今日轮动")]
        )
        service.events = [
            .context(AssistantContext(sources: [], asOf: nil, conversationID: "c-1")),
            .delta("初答"),
            .followups([AssistantFollowup(id: "f1", text: "哪些成分股跌得最多？")]),
            .done(AssistantDone(outcome: .completed, remainingToday: 4, isFreeQuestionAllowed: false))
        ]
        let store = makeStore(service)
        store.start(task: AssistantLaunch.marketRotationTask)
        await settle(store)

        service.events = [.context(AssistantContext(sources: [], asOf: nil, conversationID: "c-1")), .delta("一半")]
        service.streamError = APIClientError.transport(URLError(.networkConnectionLost))
        store.ask(store.followups[0])
        await settle(store)
        #expect(store.turns.last?.state == .interrupted)
        #expect(store.canRetryLast == true)

        service.streamError = nil
        service.events = [
            .context(AssistantContext(sources: [], asOf: nil, conversationID: "c-1")),
            .delta("完整追问回答"),
            .done(AssistantDone(outcome: .completed, remainingToday: 3, isFreeQuestionAllowed: false))
        ]
        store.retryLast()
        await settle(store)
        #expect(service.requests.last?.input == .followup(id: "f1"))
        #expect(store.turns.last?.state == .done(.completed))
        #expect(store.canRetryLast == false)
    }

    @Test @MainActor
    func retryOutOfRequestsKeepsLastTurnAndRateLimitRestoresFollowups() async {
        let service = FakeService()
        service.events = [
            .context(AssistantContext(sources: [], asOf: nil, conversationID: "c-1")),
            .delta("回答"),
            .followups([AssistantFollowup(id: "f1", text: "追问 1")]),
            .done(AssistantDone(outcome: .completed, remainingToday: 1, isFreeQuestionAllowed: true))
        ]
        let store = makeStore(service)
        store.start(task: AssistantLaunch.marketRotationTask)
        await settle(store)

        service.events = []
        service.streamError = VicuServerError.connectError(
            statusCode: 429,
            code: "resource_exhausted",
            message: "too many requests",
            reason: nil,
            metadata: [:]
        )
        store.ask(store.followups[0])
        await settle(store)
        #expect(store.notice == .rateLimited)
        #expect(store.followups.map(\.id) == ["f1"])
        #expect(store.turns.count == 1)

        service.streamError = Self.refusal("DAILY_LIMIT_REACHED", code: "resource_exhausted")
        store.ask(store.followups[0])
        await settle(store)
        #expect(store.isOutOfRequests)
        #expect(store.canRetryLast == false)
        store.retryLast()
        #expect(store.turns.count == 1)
    }

    @Test @MainActor
    func unicodeScalarsLimitAndExactDecimalFormatting() async {
        let service = FakeService()
        service.config = AssistantConfig(
            isEnabled: true,
            isFreeQuestionAllowed: true,
            remainingToday: 5,
            resetsAt: nil,
            maxQuestionCharacters: 2,
            tasks: []
        )
        let store = makeStore(service)
        store.start(task: nil)
        await settle(store)

        #expect(store.ask(question: "👨‍👩‍👧") == false)
        #expect(service.requests.isEmpty)

        let huge = Decimal(string: "123456789012345.67")!
        #expect(AppFormatter.money(huge) == "$123,456,789,012,345.67")
    }

    @Test @MainActor
    func portfolioScopeRequiresBrokerAccountBeforeFetchingOrSending() async {
        let service = FakeService()
        let store = makeStore(service, scope: .portfolio, account: { nil })
        store.start(task: "ASSISTANT_TASK_PORTFOLIO_TODAY")
        try? await Task.sleep(for: .milliseconds(25))
        #expect(store.isLoadingConfig == false)
        #expect(store.config == nil)
        store.run(AssistantTaskOption(task: "ASSISTANT_TASK_PORTFOLIO_TODAY", title: "今日盈亏来自哪里"))
        #expect(service.requests.isEmpty)
    }
}

private actor Counter {
    private var value = 0
    func next() -> Int {
        value += 1
        return value
    }
}
