import SwiftUI
import SyncCore

struct ContentView: View {
    @Bindable var store: SyncStore
    @Bindable var automation: SyncAutomation

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Melk Visual Sync").font(.title2.bold())
                    Text("Display and window colour sync · \(ServiceControls.releaseLabel)").foregroundStyle(.secondary)
                }
                Spacer()
                if store.busy { ProgressView().controlSize(.small) }
            }
            ServiceControls(store: store, automation: automation)
            Form {
                Section("Profiles and automation") { ProfileControls(automation: automation) }
                Section("Capture source") {
                    HStack {
                        Picker("Display or window", selection: $store.selectedSource) {
                            Text("Select a source").tag("")
                            ForEach(store.sources) { source in Text(source.label).lineLimit(1).tag(source.id) }
                        }
                        Button("Refresh sources") { Task { await store.refreshSources() } }
                            .disabled(store.loadingSources)
                    }
                    .disabled(store.busy)
                    Text("Grant Screen Recording access when asked. This app's windows are excluded from display sampling. Captured pixels stay in memory.")
                        .font(.caption).foregroundStyle(.secondary)
                    Picker("Colour sampling", selection: $store.samplingMode) {
                        Text("Average").tag(SamplingMode.average)
                        Text("Dominant colour").tag(SamplingMode.dominant)
                    }
                    Text("Dominant colour favours larger, vivid colour regions over greys and shadows. It can look brighter and change more abruptly than Average.")
                        .font(.caption).foregroundStyle(.secondary)
                    HStack {
                        Text("Saturation")
                        Slider(value: $store.saturation, in: 0...3, step: 0.1)
                        Text("\(Int((store.saturation * 100).rounded()))%")
                            .monospacedDigit().frame(width: 110)
                    }
                    Text("100% preserves sampled saturation; higher values intensify existing colours. Greys and black stay neutral. Applies live.")
                        .font(.caption).foregroundStyle(.secondary)
                    HStack {
                        Text("Inset crop")
                        Slider(value: $store.cropInset, in: 0...0.3, step: 0.01)
                        Text("\(Int(store.cropInset * 100))% per edge").monospacedDigit().frame(width: 110)
                    }
                    HStack {
                        Text("Smoothing")
                        Slider(value: $store.smoothing, in: 0...0.95, step: 0.05)
                        Text("\(Int(store.smoothing * 100))%").monospacedDigit().frame(width: 110)
                    }
                }
                Section("Light output") {
                    Toggle("Send colours to lights", isOn: $store.sendToLights).disabled(store.busy)
                    HStack {
                        targetMenu("Left side", selection: $store.leftTargets)
                        targetMenu("Right side", selection: $store.rightTargets)
                        Button("Connect API") { Task { await store.refreshDevices() } }
                            .disabled(store.loadingDevices)
                    }
                    .disabled(store.busy)
                    Text("Choose multiple items in each side's menu. Leave an unused side empty; a controller can belong to only one side.")
                        .font(.caption).foregroundStyle(.secondary)
                    if store.sendToLights, let issue = store.mappingIssue {
                        Text(issue).font(.caption).foregroundStyle(.orange)
                    }
                    HStack {
                        Text(store.followBrightness ? "Maximum brightness" : "Brightness")
                        Slider(value: $store.brightness, in: 0...100, step: 1)
                        Text("\(Int(store.brightness))%").monospacedDigit().frame(width: 110)
                    }
                    Toggle("Dim lights with darker colours", isOn: $store.followBrightness)
                    Text("When enabled, each side follows its sampled intensity up to the brightness limit. A fully black sample requests 0% immediately; other changes are smoothed.")
                        .font(.caption).foregroundStyle(.secondary)
                    Text("Start LED API first and keep MelkLED closed. Output powers on the assigned lights. Stopping keeps their last colour and brightness.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            Text("Sampling, saturation, brightness, dimming, smoothing and crop apply live. Stop before changing source or light assignments.")
                .font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 16) {
                swatch("Left half", color: store.palette?.left)
                swatch("Right half", color: store.palette?.right)
            }
            HStack {
                Button(store.sendToLights ? "Start sync" : "Start preview") { store.start() }
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(!store.canStart)
                Button("Stop") { automation.stop() }
                    .keyboardShortcut(".", modifiers: .command)
                    .disabled(!automation.canStop)
                Spacer()
                Text("\(store.completedFrames) updates · \(store.achievedHz, specifier: "%.1f")/sec")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            Text(store.status).font(.callout)
            if let error = store.errorMessage {
                Text(error).font(.callout).foregroundStyle(.red).textSelection(.enabled)
            }
        }
        .padding(22)
        .frame(minWidth: 780, minHeight: 680)
        .onDisappear { automation.disableControl(); automation.stop() }
        .task { await store.refreshDevices(); automation.restoreRememberedControl() }
        .onOpenURL { automation.handleSetupURL($0) }
        .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
    }

    private func targetMenu(_ title: String, selection: Binding<Set<LightTarget>>) -> some View {
        Menu {
            Section("Devices") {
                ForEach(store.aliases, id: \.self) { alias in
                    targetToggle(alias, target: .device(alias), selection: selection)
                }
            }
            Section("Groups") {
                ForEach(store.groups.keys.sorted(), id: \.self) { group in
                    targetToggle(group, target: .group(group), selection: selection)
                }
            }
            Divider()
            Button("Clear selection") { selection.wrappedValue = [] }
        } label: {
            Text("\(title): \(selection.wrappedValue.isEmpty ? "Choose lights" : selection.wrappedValue.map(\.name).sorted().joined(separator: ", "))")
                .lineLimit(1)
        }
        .help("Select one or more devices or groups. Overlapping selections on the same side are deduplicated.")
    }

    private func targetToggle(_ title: String, target: LightTarget, selection: Binding<Set<LightTarget>>) -> some View {
        Toggle(title, isOn: Binding(get: { selection.wrappedValue.contains(target) }, set: { enabled in
            if enabled { selection.wrappedValue.insert(target) }
            else { selection.wrappedValue.remove(target) }
        }))
    }

    private func swatch(_ title: String, color: SampleColor?) -> some View {
        HStack {
            RoundedRectangle(cornerRadius: 8)
                .fill(color.map { Color(red: Double($0.r)/255, green: Double($0.g)/255, blue: Double($0.b)/255) } ?? Color.secondary.opacity(0.15))
                .frame(width: 58, height: 42)
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(.secondary.opacity(0.3)))
            VStack(alignment: .leading) {
                Text(title).font(.headline)
                Text(color?.hex ?? "Waiting for preview").font(.caption.monospaced()).foregroundStyle(.secondary)
                if let color {
                    Text("Target brightness: \(store.followBrightness ? LightOutput(sample: color, ceiling: Int(store.brightness)).brightness : Int(store.brightness))%")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
        }
    }
}
