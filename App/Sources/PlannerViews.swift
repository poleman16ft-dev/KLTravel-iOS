import SwiftUI
import KLTravelCore

// Ports of the Planner screens: AddScreen, InboxScreen and the Planner part of SettingsScreen.

struct PlannerAddView: View {
    @Environment(PlannerModel.self) private var p
    var body: some View {
        @Bindable var p = p
        Form {
            Section {
                Picker("Trip", selection: Binding(get: { p.activeTripId }, set: { p.selectTrip($0) })) {
                    ForEach(p.trips) { Text($0.name).tag($0.sheetId) }
                }
                Picker("Kind", selection: Binding(get: { p.formKind }, set: { p.chooseKind($0) })) {
                    Text("Activity").tag(FormKind.ACTIVITY); Text("Travel").tag(FormKind.TRAVEL); Text("Lodging").tag(FormKind.LODGING)
                }.pickerStyle(.segmented)
                if let e = p.editing { Text("Editing row \(e.rowNum) of \(e.tab)").font(KL.font(13)).foregroundStyle(KL.secondary) }
            }
            if p.isLodging {
                Section("Lodging") {
                    TextField("Name", text: $p.lodging.name)
                    TextField("Address", text: $p.lodging.address)
                    TextField("Check-in date (yyyy-mm-dd)", text: $p.lodging.checkInDate)
                    TextField("Check-in time", text: $p.lodging.checkInTime)
                    TextField("Check-out date", text: $p.lodging.checkOutDate)
                    TextField("Check-out time", text: $p.lodging.checkOutTime)
                    TextField("Confirmation #", text: $p.lodging.confirmation)
                    TextField("Phone", text: $p.lodging.phone)
                    TextField("Cost", text: $p.lodging.cost).keyboardType(.decimalPad)
                    TextField("Currency (e.g. USD)", text: $p.lodging.currency)
                    TextField("Paid on (yyyy-mm-dd)", text: $p.lodging.paid)
                    TextField("Type (Hotel, Airbnb…)", text: $p.lodging.type)
                    TextField("Website", text: $p.lodging.website)
                    TextField("Notes", text: $p.lodging.notes, axis: .vertical)
                    HStack { Button("Find the place") { p.findPlaceForLodging() }; Spacer(); Button("Search hotels") { openURL(p.hotelsLink()) } }.buttonStyle(.borderless)
                }
            } else {
                Section(p.formKind == .TRAVEL ? "Travel" : "Activity") {
                    TextField("Date (yyyy-mm-dd)", text: $p.event.date)
                    TextField("Start time (7:30 PM)", text: $p.event.startTime)
                    TextField("End time", text: $p.event.endTime)
                    TextField("Type", text: $p.event.type)
                    TextField("Title", text: $p.event.title)
                    TextField("Location", text: $p.event.location)
                    TextField("Address", text: $p.event.address)
                    if p.formKind == .TRAVEL {
                        TextField("Flight #", text: $p.event.flightNo).textInputAutocapitalization(.characters)
                        TextField("Seat", text: $p.event.seat)
                        TextField("Aircraft", text: $p.event.aircraft)
                        TextField("Cabin", text: $p.event.cabin)
                        HStack { Button("Look up the flight") { p.lookupFlight() }; Spacer(); Button("Search flights") { openURL(p.flightsLink()) } }.buttonStyle(.borderless)
                    }
                    TextField("Confirmation #", text: $p.event.confirmation)
                    TextField("Cost", text: $p.event.cost).keyboardType(.decimalPad)
                    TextField("Currency (e.g. JPY)", text: $p.event.currency)
                    TextField("Paid on (yyyy-mm-dd)", text: $p.event.paid)
                    TextField("Getting there (Drive, Grab…)", text: $p.event.transport)
                    TextField("Notes", text: $p.event.notes, axis: .vertical)
                    Button("Find the place") { p.findPlaceForEvent() }.buttonStyle(.borderless)
                }
            }
            if !p.formProblems.isEmpty { Section { ForEach(p.formProblems, id: \.self) { Text($0).foregroundStyle(KL.warn).font(KL.font(13)) } } }
            Section {
                Button(p.editing == nil ? "Save to the sheet" : "Update the sheet") { p.saveForm() }.buttonStyle(.borderedProminent).disabled(p.busy != nil)
                if p.editing != nil { Button("Cancel edit") { p.cancelEdit() } } else { Button("Clear") { p.clearForm() } }
            }
            if p.busy != nil { Section { HStack { ProgressView(); Text(p.busy ?? "") } } }
        }
        .navigationTitle("Add")
        .snack($p.snack)
        .confirmationDialog(p.pick?.title ?? "", isPresented: Binding(get: { p.pick != nil }, set: { if !$0 { p.pick = nil } }), titleVisibility: .visible) {
            ForEach(Array((p.pick?.options ?? []).enumerated()), id: \.offset) { _, o in Button("\(o.label)\n\(o.detail)") { o.apply() } }
        }
        .onAppear { p.refreshTripsFromTravel() }
    }
}

struct InboxView: View {
    @Environment(PlannerModel.self) private var p
    @State private var folder = ""
    @State private var keyword = ""
    @State private var account = ""
    var body: some View {
        @Bindable var p = p
        List {
            Section("Scan your email") {
                if p.accounts.isEmpty { Text("Add an email account in Planner settings first.").foregroundStyle(.secondary) }
                Button("Scan for bookings") { p.scanInbox() }.disabled(p.accounts.isEmpty || p.busy != nil)
                Button("Search the entire mailbox") { p.scanInbox(entire: true) }.disabled(p.accounts.isEmpty || p.busy != nil)
            }
            Section("Search one folder for this trip") {
                Picker("Account", selection: $account) { ForEach(p.accounts) { Text($0.label.isEmpty ? $0.user : $0.label).tag($0.id) } }
                Button("Load folders") { p.loadFolders(account) }.disabled(account.isEmpty)
                if !p.mailFolders.isEmpty { Picker("Folder", selection: $folder) { ForEach(p.mailFolders) { Text($0.name).tag($0.id) } } }
                TextField("Keyword (optional)", text: $keyword)
                Button("Search") {
                    if let t = p.activeTrip { p.searchTrip(t, TripMailSearch(accountId: account, folderId: folder, folderName: p.mailFolders.first { $0.id == folder }?.name ?? folder, keyword: keyword)) }
                }.disabled(folder.isEmpty || p.activeTrip == nil)
            }
            if p.busy != nil { Section { HStack { ProgressView(); Text(p.busy ?? "") } } }
            if !p.scanLog.isEmpty { Section("What was read") { ForEach(p.scanLog, id: \.self) { Text($0).font(KL.font(12)) } } }
            if !p.inbox.isEmpty {
                Section("Found") {
                    ForEach(p.inbox) { item in
                        HStack(alignment: .top) {
                            Image(systemName: item.already ? "checkmark.circle" : item.selected ? "checkmark.square.fill" : "square")
                                .onTapGesture { if !item.already { p.toggleItem(item.id) } }
                            VStack(alignment: .leading) {
                                Text(title(item.draft)).font(KL.font(15, .medium))
                                Text(sub(item.draft)).font(KL.font(12)).foregroundStyle(.secondary)
                                ForEach(item.problems, id: \.self) { Text($0).font(KL.font(12)).foregroundStyle(KL.warn) }
                            }
                            Spacer()
                            Button("Edit") { p.editItem(item) }.buttonStyle(.borderless)
                        }.opacity(item.already ? 0.5 : 1)
                    }
                    Button("Add selected to the sheet") { p.addSelected() }.buttonStyle(.borderedProminent).disabled(!p.inbox.contains { $0.selected && !$0.already })
                }
            }
        }
        .navigationTitle("Email import")
        .snack($p.snack)
        .onAppear {
            account = p.accounts.first?.id ?? ""
            if let t = p.activeTrip, let s = p.savedTripSearch(t) { account = s.accountId; folder = s.folderId; keyword = s.keyword }
        }
    }
    func title(_ d: Draft) -> String { switch d { case .event(let r, _, _, _): r.title; case .lodging(let r, _, _, _): r.name } }
    func sub(_ d: Draft) -> String {
        switch d {
        case .event(let r, _, let s, _): [r.date, r.startTime, r.confirmation, s].filter { !$0.isEmpty }.joined(separator: " · ")
        case .lodging(let r, _, let s, _): ["\(r.checkInDate) → \(r.checkOutDate)", r.confirmation, s].filter { !$0.isEmpty }.joined(separator: " · ")
        }
    }
}

struct PlannerSettingsView: View {
    @Environment(PlannerModel.self) private var p
    @State private var places = ""
    @State private var flight = ""
    @State private var claude = ""
    @State private var user = ""
    @State private var pass = ""
    @State private var provider = "gmailapp"
    @State private var newTrip = ""
    @State private var start = ""
    @State private var end = ""
    @State private var showLog = false
    var body: some View {
        @Bindable var p = p
        Form {
            Section("1. Google account (writes to your trip sheets)") {
                if p.googleAccountEmail.isEmpty {
                    Button("Connect Google account") { Task { await p.connectGoogleAccount(clientId: AppInfo.googleClientId) } }
                } else {
                    Text("Connected as \(p.googleAccountEmail)")
                    if let t = p.googleLastConnectedAt { Text("Last worked " + TripGroup.clock(Date(timeIntervalSince1970: Double(t) / 1000))).font(KL.font(12)).foregroundStyle(.secondary) }
                    Button("Test connection") { p.testScript() }
                    Button("Check my setup sheet") { Task { await p.syncMasterConfig(overwrite: true) } }.disabled(p.masterConfigBusy)
                    Button("Disconnect", role: .destructive) { p.disconnectGoogleAccount() }
                }
                if let s = p.masterConfigStatus { Text(s).font(KL.font(12)).foregroundStyle(.secondary) }
            }
            Section("Trips") {
                ForEach(p.trips) { t in
                    VStack(alignment: .leading) {
                        Text(t.name).font(KL.font(15, .medium))
                        Text([t.startDate, t.endDate].filter { !$0.isEmpty }.joined(separator: " → ")).font(KL.font(12)).foregroundStyle(.secondary)
                    }.swipeActions { Button("Remove", role: .destructive) { p.removeTrip(t.sheetId) } }
                }
                TextField("New trip name", text: $newTrip)
                TextField("Start (yyyy-mm-dd, optional)", text: $start); TextField("End (optional)", text: $end)
                Button("Make a new trip sheet from the template") { p.createTrip(newTrip, startDate: start, endDate: end) }.disabled(newTrip.trimmed.isEmpty)
                Button("Fix this trip's sheet") { p.fixSheet() }.disabled(p.activeTrip == nil)
                if let r = p.fixReport {
                    ForEach(r.structural + r.filled, id: \.self) { Text($0).font(KL.font(12)) }
                    ForEach(r.unresolved, id: \.self) { Text($0).font(KL.font(12)).foregroundStyle(KL.warn) }
                }
            }
            Section("Email accounts") {
                ForEach(p.accounts) { a in
                    Text("\(a.label.isEmpty ? a.provider : a.label): \(a.user)").swipeActions {
                        Button("Remove", role: .destructive) { p.removeAccount(a.id) }
                        Button("Test") { p.testAccount(a) }
                    }
                }
                Picker("Provider", selection: $provider) { ForEach(Providers.VISIBLE, id: \.key) { Text($0.label).tag($0.key) } }
                Text(Providers.byKey(provider).help).font(KL.font(12)).foregroundStyle(.secondary)
                if provider == "outlook" { Button("Connect Outlook") { Task { await p.connectOutlookAccount() } } }
                else {
                    if provider == "gmailapp" { Button("Open Google app passwords") { openURL("https://myaccount.google.com/apppasswords") } }
                    TextField("Email address", text: $user).keyboardType(.emailAddress).textInputAutocapitalization(.never)
                    SecureField("App password", text: $pass)
                    Button("Add account") {
                        let pr = Providers.byKey(provider)
                        p.addAccount(EmailAccount(id: UUID().uuidString, label: pr.label, provider: provider, host: pr.host, port: pr.port, user: user.trimmed, password: pass.replacingOccurrences(of: " ", with: ""), folder: pr.folder))
                        pass = ""
                    }.disabled(user.trimmed.isEmpty || pass.isEmpty)
                }
                Picker("Look back", selection: Binding(get: { p.searchDays }, set: { p.saveSearchDays($0) })) { ForEach(SearchDepth.DAY_CHOICES, id: \.self) { Text(SearchDepth.daysLabel($0)).tag($0) } }
                Picker("Keep up to", selection: Binding(get: { p.searchMax }, set: { p.saveSearchMax($0) })) { ForEach(SearchDepth.MAX_CHOICES, id: \.self) { Text("\($0) emails").tag($0) } }
                Button("Forget which emails were added") { p.forgetImported() }
            }
            Section("Keys") {
                SecureField("Places key (blank = your Travel Maps key)", text: $places); Button("Save") { p.savePlacesKey(places) }
                SecureField("Flight lookup key (blank = your Travel flight key)", text: $flight); Button("Save") { p.saveFlightKey(flight) }
                SecureField("Claude API key (reads emails no rule knows)", text: $claude); Button("Save") { p.saveClaudeKey(claude) }
                TextField("Claude model", text: Binding(get: { p.claudeModel }, set: { p.saveClaudeModel($0) }))
            }
            Section { Button("Debug log") { showLog = true } }
        }
        .navigationTitle("Planner settings")
        .snack($p.snack)
        .onAppear { places = p.placesKey; flight = p.store.flightKey; claude = p.claudeKey }
        .sheet(isPresented: $showLog) {
            NavigationStack {
                ScrollView { Text(p.debugLogText()).font(.system(size: 11, design: .monospaced)).textSelection(.enabled).padding() }
                    .toolbar { ToolbarItem { Button("Clear") { p.clearDebugLog() } } }
            }
        }
    }
}
