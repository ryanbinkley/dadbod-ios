import DadBodCore
import SwiftUI

/// Your name, your trainer and clients, invite codes, and account.
struct PeopleView: View {
    @Environment(AppModel.self) private var model
    @State private var name = ""
    @State private var invite: Invite?
    @State private var enteringCode = false
    @State private var code = ""
    @State private var confirmDelete = false
    @State private var error: String?
    @AppStorage(AIReading.key) private var aiReading = ""
    @AppStorage(AppleHealth.autoSaveKey) private var healthAutoSave = false
    /// Turning on Apple Health didn't get Health's OK.
    @State private var healthRefused = false

    var body: some View {
        NavigationStack {
            Form {
                if let me = model.me {
                    Section("Your name") {
                        TextField("Name", text: $name)
                            .textContentType(.name)
                            .onSubmit { Task { await saveName() } }
                    }

                    Section {
                        if me.trainers.isEmpty {
                            Text("No trainer linked yet.").foregroundStyle(.secondary)
                        }
                        ForEach(me.trainers) { p in personRow(p) }
                        Button { Task { await makeInvite("trainer") } } label: { Label("Invite my trainer", systemImage: "person.badge.plus") }
                    } header: { Text("Trainer") } footer: {
                        Text("Your trainer can write workouts for you, log your sets and see your progress.")
                    }

                    Section {
                        ForEach(me.clients) { p in personRow(p) }
                        Button { Task { await makeInvite("client") } } label: { Label("Invite a client", systemImage: "person.badge.plus") }
                    } header: { Text("Clients") } footer: {
                        Text("For trainers: clients you invite show up when you start a workout and on Progress.")
                    }

                    Section {
                        Button { enteringCode = true } label: { Label("I have a code", systemImage: "number") }
                    }

                    if AppleHealth.shared.isAvailable {
                        Section {
                            Toggle("Save workouts to Apple Health", isOn: Binding(get: { healthAutoSave }, set: { (on: Bool) in
                                guard on else { healthAutoSave = false; return }
                                Task {
                                    let allowed = await AppleHealth.shared.requestAccess()
                                    healthAutoSave = allowed
                                    healthRefused = !allowed
                                }
                            }))
                            .tint(Theme.gold)
                            .accessibilityIdentifier("Save workouts to Apple Health")
                        } header: { Text("Apple Health") } footer: {
                            Text(healthRefused
                                 ? "Apple Health didn't allow it. In the Health app, tap your picture, then Apps › DadBod, and turn on Workouts."
                                 : "Each workout you log is saved to Apple Health as strength training, with when it started and ended. If your Apple Watch or another app saves the same workout, DadBod's copy is left out, so it's not there twice. For one already logged, use ⋯ › Save to Apple Health on it.")
                        }
                    }

                    Section {
                        Toggle("Read workouts with AI", isOn: Binding(get: { aiReading == "on" }, set: { aiReading = $0 ? "on" : "off" }))
                            .tint(Theme.gold)
                        Link("Privacy policy", destination: AppModel.privacyURL)
                    } header: { Text("Privacy") } footer: {
                        Text("When on, the workouts you write are sent to Anthropic's Claude to read, without your name or account.")
                    }

                    Section {
                        Button("Sign out") { Task { await model.signOut() } }
                        Button("Delete my account", role: .destructive) { confirmDelete = true }
                    } footer: {
                        Text(model.isDemo ? "Demo mode: sample data, nothing is saved." : "Deleting removes your account, your sets and the workouts you wrote.")
                    }
                }
            }
            .navigationTitle("People")
            .onAppear { name = model.me?.user.name ?? "" }
            .refreshable { await model.refreshMe() }
            .sheet(item: $invite) { InviteSheet(invite: $0) }
            .alert("Enter the code", isPresented: $enteringCode) {
                TextField("Code", text: $code).textInputAutocapitalization(.characters).autocorrectionDisabled()
                Button("Link") { Task { await accept() } }
                Button("Cancel", role: .cancel) { code = "" }
            } message: {
                Text("The 6-character code (letters and numbers) your trainer or client sent you.")
            }
            .confirmationDialog("Delete your DadBod account? Your lifts can't be brought back.", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete account", role: .destructive) {
                    Task {
                        do { try await model.deleteAccount() } catch { self.error = model.handle(error) }
                    }
                }
            }
            .errorAlert($error)
        }
    }

    private func personRow(_ p: Person) -> some View {
        Text(p.displayName)
            .swipeActions {
                Button("Unlink", role: .destructive) {
                    Task {
                        do { model.me = try await model.backend.unlink(personId: p.id) } catch { self.error = model.handle(error) }
                    }
                }
            }
    }

    private func saveName() async {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, trimmed != model.me?.user.name else { return }
        do { model.me = try await model.backend.updateName(trimmed) } catch { self.error = model.handle(error) }
    }

    private func makeInvite(_ kind: String) async {
        do { invite = try await model.backend.createInvite(kind: kind) } catch { self.error = model.handle(error) }
    }

    private func accept() async {
        let c = code
        code = ""
        do { model.me = try await model.backend.acceptInvite(code: c) } catch { self.error = model.handle(error) }
    }
}

struct InviteSheet: View {
    let invite: Invite
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    private var message: String {
        let who = model.me?.user.name ?? "I"
        let role = invite.kind == "trainer" ? "my trainer" : "a client"
        return "\(who) added you as \(role) on DadBod. Open DadBod, go to People › I have a code, and enter \(invite.code)."
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                Text(invite.kind == "trainer" ? "Send this to your trainer" : "Send this to your client")
                    .font(.headline)
                Text(invite.code)
                    .font(.system(size: 48, weight: .heavy, design: .monospaced))
                    .kerning(6)
                    .textSelection(.enabled)
                Text("They enter it under People › I have a code. It works once, for 7 days.")
                    .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                ShareLink(item: message) { Label("Send the code", systemImage: "square.and.arrow.up") }
                    .buttonStyle(GoldButtonStyle())
                Spacer()
            }
            .padding(24)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium])
    }
}
