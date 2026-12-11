import SwiftUI
import SyncCore

struct ContentView: View {
    @Bindable var store: SyncStore

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Melk Visual Sync").font(.title2.bold())
                    Text("Display and window colour sync · Prototype").foregroundStyle(.secondary)
                }
                Spacer()
                if store.busy { ProgressView().controlSize(.small) }
            }
            Form {
                Section("Capture source") {
                    HStack {
                        Picker("Display or window", selection: $store.selectedSource) {
                            Text("Select a source").tag("")
                            ForEach(store.sources) { source in Text(source.label).lineLimit(1).tag(source.id) }
                        }
                        Button("Refresh sources") { Task { await store.refreshSources() } }
                            .disabled(store.loadingSources)
                    }
                    Text("Grant Screen Recording access when asked. This app's windows are excluded from display sampling. Captured pixels stay in memory.")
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
                    Toggle("Send colours to lights", isOn: $store.sendToLights)
                    HStack {
                        targetPicker("Left side", selection: $store.leftTarget)
                        targetPicker("Right side", selection: $store.rightTarget)
                        Button("Connect API") { Task { await store.refreshDevices() } }
                            .disabled(store.loadingDevices)
                    }
                    HStack {
                        Text(store.followBrightness ? "Maximum brightness" : "Brightness")
                        Slider(value: $store.brightness, in: 1...100, step: 1)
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
            .disabled(store.busy)
            HStack(spacing: 16) {
                swatch("Left half", color: store.palette?.left)
                swatch("Right half", color: store.palette?.right)
            }
            HStack {
                Button(store.sendToLights ? "Start sync" : "Start preview") { store.start() }
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(!store.canStart)
                Button("Stop") { store.stop() }
                    .keyboardShortcut(".", modifiers: .command)
                    .disabled(!store.running || store.stopping)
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
        .onDisappear { store.stop() }
    }

    private func targetPicker(_ title: String, selection: Binding<String>) -> some View {
        Picker(title, selection: selection) {
            Text("Choose light").tag("")
            ForEach(store.aliases, id: \.self) { Text($0).tag($0) }
        }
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
