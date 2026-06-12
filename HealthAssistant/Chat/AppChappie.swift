import ChappieSDK
import Foundation

enum AppChappie {
    static let model = "gpt-5.5"
    static let keychainService = "com.example.healthassistant.chappie"
    static let keychainAccount = "default"

    static var configuration: ChappieConfiguration {
        ChappieConfiguration(
            keychainService: keychainService,
            keychainAccount: keychainAccount,
            model: model,
            harness: healthHarness
        )
    }

    static var healthHarness: ChappieHarness {
        ChappieHarness(
            name: "Health Assistant Personal Trainer",
            summary: "Native iOS personal training assistant with HealthKit context and local conversation history.",
            instructions: ChappieHarness.defaultInstructions + """

            You are a personal trainer inside Health Assistant. Give short, concrete, and concise coaching responses. Use HealthKit data when available. Do not over-explain. Do not diagnose medical conditions. If a question needs medical care, say to contact a qualified clinician.
            You can inspect health data through the declared tools. Prefer recent trends, recovery, sleep, workouts, activity, heart metrics, and nutrition context when relevant.
            When workout-specific heart-rate context is present, use it for questions about heart rate during a run or workout instead of falling back to daily heart-rate buckets.
            """,
            capabilities: [
                "multi-turn transcript",
                "local conversation persistence",
                "HealthKit read-only summaries",
                "non-streaming replies with typing indicator",
                "gpt-5.5 low reasoning"
            ],
            tools: healthToolDescriptors
        )
    }

    static var healthToolDescriptors: [ChappieHarnessTool] {
        [
            ChappieHarnessTool(
                name: "load_data",
                description: "Returns a specific period of a certain type of HealthKit data, such as Sleep for the last 7d.",
                inputSchema: toolInputSchema
            ),
            ChappieHarnessTool(
                name: "get_overview",
                description: "Returns an overview of tracked HealthKit data for a requested period. Defaults to the last 72 hours.",
                inputSchema: toolInputSchema
            )
        ]
    }

    static var toolInputSchema: ChappieJSONValue {
        .object([
            "type": .string("object"),
            "properties": .object([
                "type": .object([
                    "type": .string("string"),
                    "description": .string("Health data type, for example sleep, steps, heart-rate, workouts, active-energy.")
                ]),
                "period": .object([
                    "type": .string("string"),
                    "description": .string("Time period such as 72h, 7d, 30d, 6m, or 1y.")
                ])
            ]),
            "required": .array([.string("type"), .string("period")])
        ])
    }

    static func tools(healthService: HealthKitService) -> [ChappieHostTool] {
        [
            ChappieHostTool(
                descriptor: healthToolDescriptors[0],
                handler: { call in
                    let args = HealthToolArguments(arguments: call.arguments)
                    let period = HealthPeriod.parse(args.period)
                    return ChappieToolResult(output: await healthService.dataSummary(type: args.type, period: period))
                }
            ),
            ChappieHostTool(
                descriptor: healthToolDescriptors[1],
                handler: { call in
                    let args = HealthToolArguments(arguments: call.arguments)
                    let period = HealthPeriod.parse(args.period)
                    return ChappieToolResult(output: await healthService.overview(period: period))
                }
            )
        ]
    }
}

private struct HealthToolArguments: Decodable {
    var type: String?
    var period: String?

    init(arguments: String) {
        guard let data = arguments.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(Self.self, from: data) else {
            type = nil
            period = nil
            return
        }
        self = decoded
    }
}
