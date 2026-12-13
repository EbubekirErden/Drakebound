import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct PDFExportView:View {
    var hero:Hero
    @AppStorage("lastPDFExportDirectory") private var lastDirectory = ""
    @State private var options = CharacterPDFOptions(style:.tactical,fillable:true,letter:false,companionSheets:true,playerReference:true)
    @State private var saved:URL?
    @State private var failure:String?
    @Environment(\.dismiss) private var dismiss
    var body:some View {
        VStack(alignment:.leading,spacing:16) {
            HStack { Label("Export character PDF",systemImage:"doc.richtext").font(.headline); Spacer(); Button("Done") { dismiss() } }
            Text(hero.name).font(.title2.bold())
            Text(styleSummary)
                .font(.caption).foregroundStyle(.secondary)
            Picker("Layout",selection:$options.style) {
                ForEach(CharacterPDFStyle.allCases,id:\.self) { style in Text(style.rawValue).tag(style) }
            }.pickerStyle(.segmented)
            Picker("Paper",selection:$options.letter) { Text("A4").tag(false); Text("US Letter").tag(true) }.pickerStyle(.segmented)
            VStack(alignment:.leading,spacing:10) {
                if options.style == .tactical || options.style == .classic {
                    Toggle("Fillable form fields (edit in PDF reader)",isOn:$options.fillable)
                }
                if options.style == .tactical {
                    Toggle("Companion sheet(s) (active companions & summons)",isOn:$options.companionSheets)
                }
                Toggle("Player quick reference sheet (actions, conditions, rules)",isOn:$options.playerReference)
                Divider()
                Toggle("Spell reference appendix",isOn:$options.spellDescriptions)
                Toggle("Feature reference appendix",isOn:$options.featureDescriptions)
                Toggle("Equipment reference appendix",isOn:$options.equipmentDescriptions)
                Toggle("Creature appendix",isOn:$options.creatures)
                Toggle("Journal appendix",isOn:$options.journal)
            }.font(.system(size:12)).padding(14).frame(maxWidth:.infinity,alignment:.leading).background(surface).clipShape(RoundedRectangle(cornerRadius:8))
            Text("Appendices are optional extra pages. Lists that exceed a sheet box show an overflow note or carry into the appendices.").font(.caption2).foregroundStyle(.secondary)
            if let saved {
                VStack(alignment:.leading,spacing:5) {
                    Label("Saved & opened in Finder",systemImage:"checkmark.circle.fill")
                        .font(.caption.weight(.semibold)).foregroundStyle(leaf)
                    Text(CharacterPDF.displayPath(for:saved))
                        .font(.caption2.monospaced()).foregroundStyle(.secondary)
                        .lineLimit(2).truncationMode(.middle).textSelection(.enabled)
                        .help(saved.path)
                }.padding(10).frame(maxWidth:.infinity,alignment:.leading).background(surface).clipShape(RoundedRectangle(cornerRadius:8))
            } else if let folder = CharacterPDF.defaultDirectoryURL(storedPath:lastDirectory) {
                Label("Saves to \(CharacterPDF.displayPath(for:folder)) (you can change folder in the next step)",systemImage:"folder")
                    .font(.caption2).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).help(folder.path)
            }
            if let failure { Text(failure).font(.caption).foregroundStyle(coral) }
            HStack {
                if let saved {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([saved]) }
                    Button("Open PDF") { NSWorkspace.shared.open(saved) }
                }
                Spacer()
                Button("Save PDF…") { save() }.buttonStyle(.borderedProminent)
            }
        }.padding(22).frame(width:460).tint(accent)
    }
    private var styleSummary:String {
        switch options.style {
        case .tactical:
            return "Dense play-ready record sheet: combat & actions on page 1, features & 3-column equipment on page 2, companion sheet(s), tabular spellbook, and quick reference."
        case .classic:
            return "Three-page classic character sheet: core stats on page 1, appearance & backstory on page 2, spellcasting grid on page 3."
        case .compact:
            return "Two-page compact play sheet: character essentials on page 1, spellbook on page 2."
        }
    }
    func save() {
        UserDefaults.standard.set(true,forKey:"NSNavPanelExpandedStateForSaveMode")
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.title = "Export Character PDF"
        panel.message = "Choose where to save \(hero.name)’s character sheet PDF."
        panel.directoryURL = CharacterPDF.defaultDirectoryURL(storedPath:lastDirectory)
        panel.nameFieldStringValue = CharacterPDF.suggestedFilename(for:hero.name)
        guard panel.runModal() == .OK,let url = panel.url else { return }
        do {
            try CharacterPDF.export(hero:hero,options:options,to:url)
            lastDirectory = url.deletingLastPathComponent().path
            saved = url
            failure = nil
        } catch {
            failure = "Could not export PDF. "+error.localizedDescription
        }
    }
}
