#if (DEBUG || SIDELOAD) && !targetEnvironment(simulator)
    import Perception
    import SwiftUI
    import SwiptermDarwin
    import UniformTypeIdentifiers

    /// Pairing and signing, what a new user does before building for this device.
    struct DevicePairingView: View {
        @Environment(HostLocation.self) private var location
        @Environment(XcodeStore.self) private var xcode

        @State private var accounts: [String] = []
        @State private var teams: [DeviceSetup.Team] = []
        @State private var isChoosingTeam = false
        @State private var isSigningIn = false
        @State private var isRegistering = false
        @State private var isRegistered = false

        @State private var isPaired = DeviceSupport.isPaired
        @State private var pairing: Task<Void, Never>?
        @State private var pin: String?
        @State private var isChecking = false
        @State private var isReachable = false
        @State private var isImporting = false
        @State private var alert: AlertState?

        var body: some View {
            WithPerceptionTracking {
                Form {
                    Section {
                        if pairing != nil {
                            row(pin == nil ? "Waiting for Settings…" : "PIN") {
                                if let pin {
                                    Text(pin)
                                        .font(.title2.monospacedDigit())
                                } else {
                                    ProgressView()
                                }
                            }
                            Button("Stop", role: .destructive) {
                                pairing?.cancel()
                            }
                        } else {
                            if DevicePairing.isSupported {
                                Button(action: pair) {
                                    row(isPaired ? "Pair Again" : "Pair") { badge(isPaired, "Paired") }
                                }
                            }
                            Button {
                                isImporting = true
                            } label: {
                                row("Import Pairing File") { badge(isPaired && !DevicePairing.isSupported, "Paired") }
                            }
                            if isPaired {
                                Button(action: check) {
                                    row("Check Connection") {
                                        if isChecking {
                                            ProgressView()
                                        } else {
                                            badge(isReachable, "Connected")
                                        }
                                    }
                                }
                                .disabled(isChecking)
                                Button("Remove Pairing", role: .destructive, action: remove)
                            }
                        }
                    } header: {
                        Text("Pairing")
                    } footer: {
                        if pairing != nil {
                            Text("In Settings, open Privacy & Security › Developer Mode and tap Pair with Swipterm.")
                        }
                    }
                    Section {
                        ForEach(accounts, id: \.self) { account in
                            XcodeLabel(title: xcode.accountName(for: account), detail: account)
                        }
                        if accounts.isEmpty {
                            Button("Sign In") {
                                isSigningIn = true
                            }
                            .disabled(!xcode.hasInstallations)
                        }
                        Button {
                            register(nil)
                        } label: {
                            row("Register This Device") {
                                if isRegistering {
                                    ProgressView()
                                } else {
                                    badge(isRegistered, "Registered")
                                }
                            }
                        }
                        .disabled(!isPaired || accounts.isEmpty || isRegistering)
                    } header: {
                        Text("Signing")
                    } footer: {
                        Text("Signing in needs Xcode installed. In your project's folder: build, iinstall, or binstall for both.")
                    }
                }
                .navigationTitle("This Device")
                .navigationBarTitleDisplayMode(.inline)
                .alert($alert)
                .confirmationDialog("Team", isPresented: $isChoosingTeam, titleVisibility: .visible) {
                    ForEach(teams) { choice in
                        Button(choice.team.name) { register(choice) }
                    }
                }
                .fileImporter(isPresented: $isImporting, allowedContentTypes: [.data]) { result in
                    importFile(result)
                }
                .onDisappear {
                    pairing?.cancel()
                }
                .task(id: xcode.isAvailable) {
                    await loadAccounts()
                }
                .sheet(isPresented: $isSigningIn) {
                    AppleDeveloperSignInView(
                        anisetteServer: {
                            let mac = try await xcode.virtualMac()
                            return mac.usesAnisetteServer ? mac.server : nil
                        },
                        signIn: { prompt, server in
                            try await xcode.signIn(using: prompt, anisetteServer: server)
                        },
                        onSuccess: {
                            Task { await loadAccounts() }
                        }
                    )
                }
            }
        }

        private func row(_ title: LocalizedStringKey, @ViewBuilder trailing: () -> some View) -> some View {
            HStack {
                Text(title)
                Spacer()
                trailing()
            }
        }

        @ViewBuilder
        private func badge(_ isShown: Bool, _ title: LocalizedStringKey) -> some View {
            if isShown {
                ContainerBadge(title: title, foreground: .tint, background: .tint.opacity(0.15))
            }
        }

        private func show(_ error: any Error) {
            alert = AlertState(title: String(localized: "This Device"), message: error.localizedDescription)
        }

        private func loadAccounts() async {
            guard xcode.isAvailable else { return }
            do {
                // Signing in needs an installed Xcode.
                try await xcode.refresh()
                accounts = try await xcode.accounts()
            } catch {
                show(error)
            }
        }

        /// Registers with `choice`, or with the only team there is. With more than one it asks which.
        private func register(_ choice: DeviceSetup.Team?) {
            isRegistering = true
            Task {
                defer { isRegistering = false }
                do {
                    var selected = choice
                    if selected == nil {
                        teams = try await DeviceSetup.teams(of: xcode)
                        guard teams.count == 1 else {
                            if teams.isEmpty {
                                throw DeviceSupport.Failure(message: "The account has no developer team.")
                            }
                            isChoosingTeam = true
                            return
                        }
                        selected = teams[0]
                    }
                    guard let selected else { return }
                    _ = try await DeviceSetup.register(with: selected, of: xcode)
                    isRegistered = true
                } catch {
                    show(error)
                }
            }
        }

        private func pair() {
            pin = nil
            isReachable = false
            pairing = Task {
                do {
                    try await DevicePairing.pair(location: location) { pin = $0 }
                } catch is CancellationError {
                } catch {
                    if !Task.isCancelled {
                        show(error)
                    }
                }
                isPaired = DeviceSupport.isPaired
                pairing = nil
            }
        }

        private func check() {
            isChecking = true
            isReachable = false
            Task {
                do {
                    try await DeviceSupport.perform { _ = try DeviceTunnel().identity() }
                    isReachable = true
                } catch {
                    show(error)
                }
                isChecking = false
            }
        }

        private func importFile(_ result: Result<URL, any Error>) {
            do {
                let url = try result.get()
                let isScoped = url.startAccessingSecurityScopedResource()
                defer {
                    if isScoped {
                        url.stopAccessingSecurityScopedResource()
                    }
                }
                try DeviceSupport.importRecord(from: url)
                isReachable = false
            } catch {
                show(error)
            }
            isPaired = DeviceSupport.isPaired
        }

        private func remove() {
            do {
                try FileManager.default.removeItem(at: DeviceSupport.recordURL)
                isReachable = false
                isRegistered = false
            } catch {
                show(error)
            }
            isPaired = DeviceSupport.isPaired
        }
    }
#endif
