#if (DEBUG || SIDELOAD) && !targetEnvironment(simulator)
    import Foundation
    import SwiptermKit

    /// What makes `xcodebuild` and `devicectl` of a container work with the device that runs it.
    enum DeviceSetup {
        nonisolated struct Team: Identifiable {
            let account: String
            let team: XcodeTeam

            var id: String {
                team.id
            }
        }

        static func teams(of xcode: XcodeStore) async throws -> [Team] {
            var found: [Team] = []
            let accounts = try await xcode.accounts()
            guard !accounts.isEmpty else {
                throw DeviceSupport.Failure(message: "sign in with your Apple Account first")
            }
            for account in accounts {
                let portal = try xcode.portal(for: account)
                for team in try await portal.teams() where team.kind != .appStoreConnect && !found.contains(where: { $0.id == team.id }) {
                    found.append(Team(account: account, team: team))
                }
            }
            return found
        }

        /// Registers this device with the team, so that provisioning profiles include it, and points `devicectl` of
        /// the installed Xcode versions at it. Returns false if the team had it already.
        static func register(with choice: Team, of xcode: XcodeStore) async throws -> Bool {
            let device = try await DeviceSupport.perform { try DeviceTunnel().identity() }
            let added = try await xcode.portal(for: choice.account)
                .register(deviceID: device.identifier, name: device.name, for: choice.team)
            try await xcode.installDeviceControl(script(identifier: device.identifier, name: device.name))
            return added
        }

        /// Puts `build`, `iinstall` and `binstall` into a macOS container. A command of the same name that is not from
        /// here stays.
        nonisolated static func installCommands(on fileSystem: any GuestFileSystem) async {
            // It is there already in most containers.
            try? await fileSystem.createDirectory("/usr/local/bin", withIntermediateDirectories: true)
            for name in ["build", "iinstall", "binstall"] {
                let path = "/usr/local/bin/\(name)"
                if let current = try? await fileSystem.contentsIfPresent(at: path),
                   !String(decoding: current, as: UTF8.self).contains("# swipterm-build-command")
                {
                    continue
                }
                try? await fileSystem.writeFile(path, contents: Data(buildScript.utf8), permissions: 0o755)
            }
        }

        /// One script that goes by the name it is run as.
        private nonisolated static let buildScript = #"""
        #!/bin/zsh
        # swipterm-build-command
        # build      builds the Xcode project of the current folder for the device that runs Swipterm
        # iinstall   installs what the last build made
        # binstall   does both
        fail() { print -u2 -- "$1"; exit 1 }

        projects=(*.xcodeproj(N/))
        (( $#projects )) || fail "No Xcode project in this folder. cd into your project's folder first."
        if (( $#projects > 1 )); then
            PS3="Project number: "
            select project in $projects; do [[ -n $project ]] && break; done
        else
            project=$projects[1]
        fi
        [[ -n $project ]] || exit 1
        # Named after the folder too, so that two projects of one name keep their builds apart.
        derived=$HOME/Library/Developer/RunOnDevice/${project:r}-$(print -rn -- $PWD | cksum | cut -d' ' -f1)
        products=$derived/Build/Products

        install_app() {
            apps=($products/*-iphoneos/*.app(N/om))
            (( $#apps )) || fail "Nothing built yet. Run build first."
            swipterm device install $apps[1]
        }
        if [[ ${0:t} == iinstall ]]; then
            install_app
            exit
        fi

        container=(-project $project)
        key=project
        if [[ -d ${project:r}.xcworkspace ]]; then
            container=(-workspace ${project:r}.xcworkspace)
            key=workspace
        fi
        list=$(xcodebuild -list -json $container) || fail "Xcode could not read $project."
        count=$(print -r -- $list | plutil -extract $key.schemes raw -o - -) || fail "$project has no schemes."
        schemes=()
        for (( i = 0; i < count; i++ )); do
            schemes+=("$(print -r -- $list | plutil -extract $key.schemes.$i raw -o - -)")
        done
        (( $#schemes )) || fail "$project has no schemes."
        if (( $#schemes > 1 )); then
            PS3="Scheme number: "
            select scheme in $schemes; do [[ -n $scheme ]] && break; done
        else
            scheme=$schemes[1]
        fi
        [[ -n $scheme ]] || exit 1

        team=$(swipterm device register $1) || exit 1
        rm -rf $products
        xcodebuild $container -scheme $scheme -destination generic/platform=iOS -derivedDataPath $derived \
            -allowProvisioningUpdates DEVELOPMENT_TEAM=$team build || fail "The build failed."
        [[ ${0:t} == build ]] || install_app

        """#

        /// Stands in for `devicectl`, which cannot see the device it runs on. It passes on what it does not handle.
        private static func script(identifier: String, name: String) -> String {
            func quoted(_ text: String) -> String {
                "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
            }
            return #"""
            #!/bin/zsh
            # swipterm-device-control
            original="${0:h}/devicectl.xcode"
            identifier=\#(quoted(identifier))
            name=\#(quoted(name))

            if [[ "$1 $2" == "list devices" && "$*" != *--json-output* ]] && swipterm device list >/dev/null 2>&1; then
                printf '%-24s %-40s %s\n' Name Identifier State "$name" "$identifier" connected
                exit 0
            fi
            if [[ "$1 $2 $3" == "device install app" ]]; then
                device= app=
                arguments=("${@:4}")
                while (( $#arguments )); do
                    case "$arguments[1]" in
                        --device|-d) device="$arguments[2]"; shift 2 arguments ;;
                        --device=*) device="${arguments[1]#*=}"; shift arguments ;;
                        -*) shift arguments ;;
                        *) app="$arguments[1]"; shift arguments ;;
                    esac
                done
                if [[ "$device" == "$identifier" || "$device" == "$name" ]]; then
                    exec swipterm device install "$app"
                fi
            fi
            if [[ "$1 $2 $3" == "device process launch" && ( "$*" == *"$identifier"* || "$*" == *"$name"* ) ]]; then
                print -u2 "Swipterm cannot launch apps on this device yet. Tap the app's icon to open it."
                exit 1
            fi
            exec "$original" "$@"

            """#
        }
    }
#endif
