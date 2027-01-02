import AppKit
import SwiftUI

enum SetupStep: String, CaseIterable {
    case cloud, mind, voice, more

    var name: String { switch self { case .cloud: "Cloudflare"; case .mind: "AI"; case .voice: "Voice"; case .more: "Accounts" } }
    var title: String {
        switch self {
        case .cloud: "Keep your keys on your Cloudflare"
        case .mind: "Choose your AI"
        case .voice: "Choose a voice"
        case .more: "Connect what you use"
        }
    }
    var about: String {
        switch self {
        case .cloud: "Every key and sign-in is locked on this Mac first, so Cloudflare can’t read them. A free account is enough."
        case .mind: "It’s what Eevee thinks with. You pay the company directly."
        case .voice: "It hears you, and speaks for Eevee."
        case .more: "You can also do this later, in Settings."
        }
    }
    var after: SetupStep? { Self.allCases.firstIndex(of: self).flatMap { $0 + 1 < Self.allCases.count ? Self.allCases[$0 + 1] : nil } }
    var before: SetupStep? { Self.allCases.firstIndex(of: self).flatMap { $0 > 0 ? Self.allCases[$0 - 1] : nil } }

    static func first(cloud: Bool, mind: Bool, voice: Bool) -> SetupStep { !cloud ? .cloud : !mind ? .mind : !voice ? .voice : .more }
}

struct SetupView: View {
    let model: EeveeModel
    private var ring: KeyRing { model.ring }
    private var at: SetupStep { model.setupStep }
    private var locked: Bool { model.vault.on }

    var body: some View {
        VStack(spacing: 0) {
            steps.padding(.top, 46).padding(.horizontal, 28)
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    if at == .cloud { Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 64, height: 64).padding(.leading, -5).padding(.bottom, -8).accessibilityHidden(true) }
                    VStack(alignment: .leading, spacing: 8) {
                        Text(at.title).font(.ui(26, .semibold)).tracking(-0.4).accessibilityAddTraits(.isHeader)
                        Text(at.about).foregroundStyle(.secondary).lineSpacing(3)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    page
                }
                .frame(maxWidth: 520, alignment: .leading).padding(.horizontal, 28).padding(.top, 40).padding(.bottom, 32).frame(maxWidth: .infinity)
            }
            .id(at).scrollBounceBehavior(.basedOnSize).transition(.opacity)
            foot
        }
        .animation(.fluid, value: at).animation(.fluid, value: ring.state).animation(.fluid, value: ring.relay).animation(.fluid, value: model.phoneCode).animation(.fluid, value: ring.moved).animation(.fluid, value: model.vault.state)
        .overlay(alignment: .bottom) {
            if let moved = ring.moved { Text(moved).padding(.horizontal, 18).frame(height: 42).glassEffect(.regular, in: .capsule).padding(.bottom, 84).transition(.fluid(from: 0.94, anchor: .bottom)) }
        }
    }

    private func done(_ step: SetupStep) -> Bool {
        switch step {
        case .cloud: locked
        case .mind: ring.works(ring.mind)
        case .voice: ring.enough && (at == .more)
        case .more: false
        }
    }

    private func open(_ step: SetupStep) -> Bool { step == .cloud || (model.pastCloud || ring.enough) && (step == .mind || ring.works(ring.mind) && (step == .voice || ring.works(ring.speech))) }

    private var steps: some View {
        ViewThatFits(in: .horizontal) { row(named: true); row(named: false) }.frame(maxWidth: 520)
    }

    private func row(named: Bool) -> some View {
        HStack(spacing: 10) {
            ForEach(Array(SetupStep.allCases.enumerated()), id: \.element) { n, step in
                if n > 0 { Capsule().fill(Color.hairline).frame(minWidth: 10, maxWidth: .infinity, minHeight: 1, maxHeight: 1) }
                Button { model.setupStep = step } label: {
                    HStack(spacing: 8) {
                        ZStack {
                            Circle().fill(step == at ? Color.marker : .ink.opacity(0.08))
                            if done(step), step != at { Icon("checkmark", size: 13).foregroundStyle(Color.ink) } else {
                                Text("\(n + 1)").font(.ui(12, .semibold)).foregroundStyle(step == at ? Color.onMarker : .ink.opacity(0.6))
                            }
                        }
                        .frame(width: 24, height: 24)
                        if named || step == at { Text(step.name).font(.ui(13, step == at ? .semibold : .regular)).foregroundStyle(step == at ? Color.ink : .ink.opacity(0.6)).fixedSize() }
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain).disabled(!open(step)).allowsHitTesting(step != at).accessibilityLabel("\(step.name), step \(n + 1) of \(SetupStep.allCases.count)").accessibilityAddTraits(step == at ? .isSelected : [])
            }
        }
    }

    @ViewBuilder private var page: some View {
        switch at {
        case .cloud: CloudStep(model: model)
        case .mind: Picks(ring: ring, all: Service.minds, chosen: ring.mind) { ring.mind = $0 }
        case .voice: Picks(ring: ring, all: Service.speakers, chosen: ring.speech) { ring.speech = $0 }
        case .more: MoreStep(model: model)
        }
    }

    private var foot: some View {
        HStack(spacing: 10) {
            if let before = at.before { Button("Back") { model.setupStep = before }.buttonStyle(QuietButton()) }
            Spacer(minLength: 8)
            switch at {
            case .cloud:
                if !locked, ring.enough { Button("Not now") { withAnimation(.fluid) { model.endSetup() } }.buttonStyle(QuietButton()).disabled(ring.relay.busy || model.vault.state == .busy) }
                go("Continue", locked || model.pastCloud)
            case .mind: go("Continue", ring.works(ring.mind))
            case .voice:
                if !ring.works(ring.speech) { Button("Use this Mac’s voice") { ring.speech = .mac; model.setupStep = .more }.buttonStyle(QuietButton()) }
                go("Continue", ring.works(ring.speech))
            case .more:
                if case .failed(let why) = model.setup {
                    Text(why).foregroundStyle(.red).lineLimit(3)
                    Button("Try again") { model.retry() }.buttonStyle(QuietButton())
                } else if model.setup == .starting { ProgressView().controlSize(.small) }
                Button("Start using Eevee") { withAnimation(.fluid) { model.endSetup() } }.buttonStyle(InkButton()).keyboardShortcut(.defaultAction).disabled(!ring.enough || model.setup != .ready)
            }
        }
        .frame(maxWidth: 520).padding(.horizontal, 28).padding(.vertical, 18).frame(maxWidth: .infinity)
        .overlay(alignment: .top) { Color.hairline.frame(height: 1) }
    }

    private func go(_ name: String, _ can: Bool = true) -> some View {
        Button(name) { if let after = at.after { model.setupStep = after } }.buttonStyle(InkButton()).keyboardShortcut(can ? .defaultAction : nil).disabled(!can)
    }
}

private struct Picks: View {
    let ring: KeyRing
    let all: [Service], chosen: Service
    let choose: (Service) -> Void

    var body: some View {
        VStack(spacing: 8) {
            ForEach(all) { one in
                KeyPanel {
                    if one == chosen { if one == .mac { NearRow() } else { KeyRow(ring: ring, service: one).id(one) } } else {
                        Button { choose(one) } label: {
                            HStack(spacing: 13) {
                                if one == .mac { Icon("desktop", size: 20).foregroundStyle(.secondary).frame(width: 20) } else { KeyTile(logo: one.logo) }
                                Text(one.name).fontWeight(.medium)
                                Spacer(minLength: 8)
                                if one == .mac { Text("Free, no key").foregroundStyle(.secondary) } else if ring.works(one) { Text("Connected").foregroundStyle(.secondary) }
                            }
                            .padding(.horizontal, 15).frame(minHeight: 48).contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .overlay { if one == chosen { RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.marker, lineWidth: 1.5) } }
                .accessibilityElement(children: .contain).accessibilityAddTraits(one == chosen ? .isSelected : [])
            }
        }
        .animation(.fluid, value: chosen)
    }
}

private struct CloudStep: View {
    let model: EeveeModel
    private var ring: KeyRing { model.ring }
    private var vault: KeyVault { model.vault }
    private var asking: Bool { switch ring.relay { case .setting, .choosing, .taken: true; default: false } }

    var body: some View {
        KeyPanel {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 13) {
                    KeyTile(logo: "cloudflare")
                    Text("Cloudflare").fontWeight(.medium)
                    Spacer(minLength: 8)
                    if vault.on { Text("Connected").foregroundStyle(.secondary) }
                }
                .frame(minHeight: 24)
                Group {
                    if vault.on { Text("Your keys go there from now on. What opens them stays in this Mac’s keychain.").font(.ui(13)).foregroundStyle(.secondary).lineSpacing(2).fixedSize(horizontal: false, vertical: true) }
                    else if asking { CloudForm(ring: ring, action: "Connect") }
                    else if vault.state == .busy { HStack(spacing: 9) { ProgressView().controlSize(.small); Text("Trying the lock").foregroundStyle(.secondary) } }
                    else if vault.state == .others {
                        Text("There are keys on your Cloudflare that this Mac can’t open, perhaps from another Mac. Replacing them deletes them.").foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                        Button("Replace them") { Task { await vault.turnOn(replacing: true) } }.buttonStyle(QuietButton())
                    } else if case .failed(let why) = vault.state {
                        Text(why).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                        Button("Try again") { Task { await vault.turnOn() } }.buttonStyle(QuietButton())
                        CloudForm(ring: ring, action: "Connect again")
                    } else if ring.relay == .ready || ring.relay == .idle && vault.hasRelay && vault.state != .old { Button("Keep keys there") { Task { await vault.turnOn() } }.buttonStyle(InkButton()) }
                    else { CloudForm(ring: ring, action: "Connect") }
                }
                .padding(.leading, 33)
            }
            .padding(15)
        }
    }
}

struct CloudForm: View {
    let ring: KeyRing
    var action = "Set it up"

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            switch ring.relay {
            case .setting(let now): steps(now)
            case .choosing(let all):
                VStack(alignment: .leading, spacing: 10) {
                    Text("This token can see more than one account. Which one should Eevee use?").fixedSize(horizontal: false, vertical: true)
                    ForEach(all) { one in Button(one.name) { ring.choose(one) }.buttonStyle(QuietButton()) }
                }
            case .taken(let account):
                Text("Another Mac already uses Eevee on this Cloudflare account. Using it here stops that Mac’s phones, and the keys it keeps there.").foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Button("Use it here") { ring.take(over: account) }.buttonStyle(QuietButton())
                    Button("Use another account") { ring.forgetToken() }.buttonStyle(QuietButton())
                }
            case .failed(let why):
                Text(why).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                if ring.hasToken { Button("Try again") { ring.again(.cloudflare) }.buttonStyle(QuietButton()) }
                field
            case .idle, .ready:
                if ring.hasToken { Button(action) { ring.again(.cloudflare) }.buttonStyle(InkButton()) } else {
                    Text(Service.cloudflare.steps).font(.ui(13)).foregroundStyle(.secondary).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                    field
                }
            }
        }
    }

    private var field: some View { KeyField(service: .cloudflare, get: "Create a token", action: action) { ring.take($0, for: .cloudflare) } }

    private func steps(_ now: RelaySetup.Step) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            ForEach(RelaySetup.Step.allCases, id: \.self) { step in
                HStack(spacing: 10) {
                    ZStack {
                        if step.rawValue < now.rawValue { Icon("checkmark", size: 14).foregroundStyle(Color.allowed).transition(.fluid(from: 0.5)) }
                        else if step == now { ProgressView().controlSize(.small) }
                        else { Circle().fill(.primary.opacity(0.18)).frame(width: 6, height: 6) }
                    }
                    .frame(width: 18, height: 18)
                    Text(step.name).foregroundStyle(step.rawValue <= now.rawValue ? .primary : .secondary)
                }
            }
        }
    }
}

private struct MoreStep: View {
    let model: EeveeModel
    private var plugs: Plugs { model.plugs }
    private var known: [Plug] { Plug.known.map(\.plug).filter { $0.command == nil } }

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            KeyPanel { PhoneSetup(model: model) }
            Group_ {
                GoogleRow(model: model)
                Rule(inset: 49)
                SpotifyRow(model: model)
                ForEach(known) { one in
                    Rule(inset: 49)
                    let mine = plugs.all.first { $0.name == one.name }, state = mine.flatMap { plugs.states[$0.id] }
                    Setting(title: one.name, detail: mine.map(plugs.says) ?? "", icon: "plug_connected", logo: one.logo) {
                        if let mine {
                            if state == .on { Text("Connected").foregroundStyle(.secondary) } else if state == .sign_in || state == .failed { Button("Sign in") { plugs.signIn(mine) }.buttonStyle(QuietButton()) } else { ProgressView().controlSize(.small) }
                        } else { Button("Connect") { plugs.add([one]) }.buttonStyle(QuietButton()).accessibilityLabel("Connect \(one.name)") }
                    }
                }
            }
            .animation(.fluid, value: plugs.all).animation(.fluid, value: plugs.states)
            .disabled(model.setup != .ready).opacity(model.setup == .ready ? 1 : 0.5)
            if model.setup == .ready { Group_(title: "Coming from another Mac") { BackupForm(it: model.backup, bringsOnly: true).padding(15) } }
        }
        .animation(.fluid, value: model.setup)
    }
}
