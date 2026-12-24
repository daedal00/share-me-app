import SwiftUI
import ShareMeKit

/// Who's in it, and the ways out: for someone else, or for oneself.
struct PeopleSheet: View {
    private struct Asking {
        let plan: SharedRemovalPlan
        let words: SharedWords.Removal
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(Sharing.self) private var sharing
    let id: UUID
    /// Asks whether to leave, once this is closed.
    let onLeave: () -> Void
    @State private var asking: Asking?
    @State private var problem: String?
    @State private var isPlanning = false
    @State private var isInviting = false
    @State private var report: SharedReport?

    var body: some View {
        NavigationStack {
            ScrollView {
                if let shared = sharing[id] {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(shared.people) { person($0, in: shared) }
                        ForEach(shared.strangers.sorted { $0.text < $1.text }, id: \.self) { stranger($0, in: shared) }
                        if shared.isMine, shared.canChange, shared.people.count + shared.strangers.count == 1 {
                            Text("Only you so far. Invite someone, and they show up here.").foregroundStyle(Color.inkSecondary).padding(.vertical, 16)
                        }
                        if let problem { ProblemLabel(problem).padding(.top, 16).accessibilityIdentifier("peopleProblem") }
                        if !shared.isOver { ways(shared).padding(.top, 20) }
                    }
                    .foregroundStyle(Color.ink)
                    .padding(.horizontal, Metrics.margin)
                    .padding(.bottom, 24)
                    .frame(maxWidth: Metrics.textWidth, alignment: .leading)
                    .frame(maxWidth: .infinity)
                }
            }
            .background(Color.page)
            .navigationTitle("People")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.fontWeight(.semibold) } }
        }
        .sheet(isPresented: $isInviting) { InviteSheet(id: id) }
        .sheet(item: $report) { report in if let shared = sharing[id] { ReportSheet(report: report, shared: shared) } }
        .alert(asking?.words.title ?? "", isPresented: Binding { asking != nil } set: { if !$0 { asking = nil } }, presenting: asking) { asking in
            Button(asking.words.button, role: .destructive) { remove(asking.plan) }
            Button(asking.words.shouldWait ? "Wait" : "Cancel", role: .cancel) {}
        } message: {
            Text($0.words.text)
        }
    }

    // MARK: Rows

    private func person(_ person: SharedDisplay.Person, in shared: SharedDisplay) -> some View {
        let detail = [person.isMe ? "You" : nil, person.isOwner ? "Started this" : nil].compactMap { $0 }.joined(separator: " · ").nonEmpty
        return row(person.name, detail, letter: person.name) {
            HStack(spacing: 16) {
                if let offered = SharedReport.offered(.person(person), in: shared) {
                    Button("Report…") { report = offered }.buttonStyle(WordButtonStyle(color: .inkSecondary, fills: false)).accessibilityLabel("Report \(person.name)")
                }
                if shared.isMine, !person.isMe, shared.canChange { removeButton(person.id, name: person.name) }
            }
        }
    }

    /// They nearly always just joined, so removing them isn't offered until they've had time to say who they are.
    private func stranger(_ person: SharedID, in shared: SharedDisplay) -> some View {
        let isLate = shared.lateStrangers.contains(person)
        return row("Someone new", isLate ? "Hasn’t said who they are" : "Just joined. Wait for them to open \(AppInfo.name).", letter: "?") {
            if isLate, shared.isMine { removeButton(person, name: "someone new") }
        }
    }

    private func row(_ name: String, _ detail: String?, letter: String, @ViewBuilder trailing: () -> some View) -> some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            HStack(spacing: 12) {
                PersonCircle(name: letter)
                VStack(alignment: .leading, spacing: 1) {
                    Text(name).font(.headline)
                    if let detail { Text(detail).font(.subheadline).foregroundStyle(Color.inkSecondary) }
                }
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
            // Under the name, not under the circle.
            trailing().padding(.leading, typeSize.isAccessibilitySize ? 52 : 0)
        }
        .padding(.vertical, 12)
        .frame(minHeight: 64)
        .overlay(alignment: .bottom) { Hairline() }
    }

    private func removeButton(_ person: SharedID, name: String) -> some View {
        Button("Remove") { ask(person) }
            .buttonStyle(WordButtonStyle(fills: false))
            .busy(isPlanning || sharing.isWorking)
            .accessibilityLabel("Remove \(name)")
    }

    @ViewBuilder
    private func ways(_ shared: SharedDisplay) -> some View {
        if shared.canInvite {
            Button { isInviting = true } label: { OptionLabel(text: "Invite Someone", symbol: "person.badge.plus") }.buttonStyle(.option).accessibilityIdentifier("inviteFromPeople")
        }
        if shared.isMine, shared.hasInvites, !shared.isPaused { CancelInvitesRow(id: id) }
        Button {
            dismiss()
            onLeave()
        } label: {
            OptionLabel(text: shared.isMine ? "Stop Sharing" : "Leave", symbol: shared.isMine ? "person.2.slash" : "rectangle.portrait.and.arrow.right", color: .accentText, leadsOn: false)
        }
        .buttonStyle(.option)
        .accessibilityIdentifier("leaveShared")
        if !shared.isMine, let owner = shared.owner {
            Text("Only \(owner.name) can invite or remove people.").font(.footnote).foregroundStyle(Color.inkSecondary).padding(.top, 12)
        }
    }

    // MARK: Removing

    /// Looks first at who's really in it now, so the question says everything that a yes would do.
    private func ask(_ person: SharedID) {
        guard !isPlanning else { return }
        (isPlanning, problem) = (true, nil)
        Task {
            do {
                let plan = try await sharing.service.planRemoval(of: person, from: id)
                await sharing.refresh()
                if let shared = sharing[id] { asking = Asking(plan: plan, words: SharedWords.removal(plan, from: shared)) }
            } catch {
                problem = SharedWords.problem(error, while: .removing)
            }
            isPlanning = false
        }
    }

    private func remove(_ plan: SharedRemovalPlan) {
        Task {
            do { try await sharing.once { try await sharing.service.remove(plan, from: id) } } catch {
                await sharing.refresh()
                problem = SharedWords.problem(error, while: .removing)
            }
        }
    }
}
