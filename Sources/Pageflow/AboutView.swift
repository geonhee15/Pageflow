import SwiftUI

enum AppInfo {
    static let developer = "Geonhee"
    static let github = URL(string: "https://github.com/geonhee15")!
    static let repository = URL(string: "https://github.com/geonhee15/Pageflow")!
    static var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "개발판" }
}

struct AboutView: View {
    var body: some View {
        VStack(spacing: 0) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 148, height: 148)
            Text("Pageflow").font(.system(size: 30, weight: .regular, design: .serif)).padding(.top, 8)
            Text("페이지플로우 \(AppInfo.version)").foregroundStyle(.secondary).padding(.top, 3)
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 18, verticalSpacing: 9) {
                row("개발자") { Link("\(AppInfo.developer) (@geonhee15)", destination: AppInfo.github) }
                row("함께 개발") { Text("Claude Opus 5.6") }
                row("소스 코드") { Link("geonhee15/Pageflow", destination: AppInfo.repository) }
                row("라이선스") { Text("MIT") }
            }
            .padding(.top, 22)
            Text("아이콘과 표지는 옛 책의 면지에 쓰던 마블지를\n물 위의 잉크를 계산해 그린 것입니다.")
                .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).lineSpacing(3).fixedSize().padding(.top, 22)
        }
        .padding(.horizontal, 44).padding(.top, 18).padding(.bottom, 30)
        .frame(width: 380)
        .tint(.madder)
    }

    private func row<V: View>(_ label: String, @ViewBuilder _ value: () -> V) -> some View {
        GridRow { Text(label).foregroundStyle(.secondary).gridColumnAlignment(.trailing); value() }
    }
}

struct SettingsView: View {
    @Bindable private var settings = AppSettings.shared
    @State private var models: [String] = []
    @State private var checked = false

    var body: some View {
        Form {
            Section("읽기") {
                Toggle("글을 고르면 바로 뜻 보여 주기", isOn: $settings.lookupOnSelect)
            }
            Section {
                Picker("문맥 풀이", selection: $settings.provider) { ForEach(AIProvider.allCases) { Text($0.label).tag($0) } }
                if settings.provider == .apple, let why = Explainer.problem(.apple) { Text(why).font(.callout).foregroundStyle(.secondary) }
                if settings.provider == .ollama {
                    if models.isEmpty {
                        HStack {
                            Text(checked ? "Ollama가 켜져 있지 않거나 받은 모델이 없어요." : "모델을 찾는 중").font(.callout).foregroundStyle(.secondary)
                            Spacer()
                            Button("다시 찾기") { Task { await findModels() } }
                        }
                    } else {
                        Picker("모델", selection: $settings.ollamaModel) { ForEach(models, id: \.self) { Text($0).tag($0) } }
                    }
                }
            } header: { Text("사전") } footer: {
                Text("뜻과 예문은 macOS에 들어 있는 사전에서 찾아요. 사전 앱의 설정에서 사전을 더 켤 수 있어요. 문맥 풀이도 이 맥 안에서만 처리해요.")
                    .foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            }
            Section("보관") {
                LabeledContent("서재 폴더") { Button("Finder에서 보기") { NSWorkspace.shared.activateFileViewerSelecting([LibraryStore.shared.root]) } }
            }
            Section("정보") {
                LabeledContent("버전", value: AppInfo.version)
                LabeledContent("개발자") { Link("\(AppInfo.developer) (@geonhee15)", destination: AppInfo.github) }
                LabeledContent("함께 개발", value: "Claude Opus 5.6")
                LabeledContent("소스 코드") { Link("geonhee15/Pageflow", destination: AppInfo.repository) }
            }
        }
        .formStyle(.grouped).frame(width: 480).fixedSize(horizontal: false, vertical: true)
        .tint(.madder)
        .task(id: settings.provider) { if settings.provider == .ollama { await findModels() } }
    }

    private func findModels() async {
        models = await Ollama.models(); checked = true
        if !models.isEmpty, !models.contains(settings.ollamaModel) { settings.ollamaModel = models[0] }
    }
}
