import AppKit
import CoreGraphics
import PDFKit

enum CharacterPDFStyle:String,Codable,CaseIterable {
    case tactical = "Tactical"
    case classic = "Classic 3-page"
    case compact = "Compact 2-page"
}

struct CharacterPDFOptions {
    var style:CharacterPDFStyle = .classic
    var fillable = true
    var letter = false
    var companionSheets = true
    var playerReference = false
    var spellDescriptions = false
    var featureDescriptions = false
    var equipmentDescriptions = false
    var journal = false
    var creatures = false
}

/// A print document drawn independently of the app's dark, scrolling interface.
enum CharacterPDF {
    static func data(for hero:Hero,options:CharacterPDFOptions = CharacterPDFOptions()) throws -> Data {
        let output = NSMutableData()
        guard let consumer = CGDataConsumer(data:output) else { throw CocoaError(.fileWriteUnknown) }
        var media = CGRect(x:0,y:0,width:options.letter ? 612:595.28,height:options.letter ? 792:841.89)
        guard let context = CGContext(consumer:consumer,mediaBox:&media,[kCGPDFContextTitle:hero.name+" - Character sheet",kCGPDFContextCreator:"Drakebound"] as CFDictionary) else { throw CocoaError(.fileWriteUnknown) }
        let writer = PDFSheetWriter(context:context,size:media.size,name:hero.name,fillable:options.fillable && (options.style == .classic || options.style == .tactical))
        switch options.style {
        case .tactical:
            writer.tacticalPage1(hero)
            writer.tacticalPage2(hero)
            if options.companionSheets {
                writer.tacticalCompanionPages(hero)
            }
            writer.tacticalSpellPages(hero)
        case .classic:
            writer.beginPage("CHARACTER SHEET",runningHeader:false)
            let overflowFeatures = writer.classicPage1(hero)
            writer.beginPage("APPEARANCE & BACKSTORY",runningHeader:false)
            writer.classicPage2(hero,overflowFeatures:overflowFeatures)
            writer.beginPage("SPELLCASTING",runningHeader:false)
            writer.classicPage3(hero)
        case .compact:
            writer.beginPage("CHARACTER SHEET")
            writer.compactCharacter(hero)
            writer.beginPage("SPELLBOOK")
            writer.compactSpells(hero)
        }
        if options.playerReference {
            writer.tacticalReferencePage(hero)
        }
        if options.featureDescriptions {
            writer.beginPage("FEATURE REFERENCE")
            if (hero.featureEntries ?? []).isEmpty { writer.text(hero.features) }
            for feature in hero.featureEntries ?? [] { writer.subheading(feature.name); writer.text(feature.text) }
            let resources=(hero.counters ?? [])+(hero.featureEntries ?? []).compactMap(\.counter)
            if !resources.isEmpty { writer.section("Resources"); for counter in resources { writer.text("\(counter.name): \(counter.current)/\(counter.maximum) | \(counter.resetSummary)") } }
        }
        if options.equipmentDescriptions {
            writer.beginPage("EQUIPMENT REFERENCE")
            for item in hero.items {
                writer.subheading(item.name+" ×\(item.quantity)")
                writer.text((item.equipped ? "Equipped":"Carried")+(item.attuned == true ? " | Attuned":""),size:8)
                writer.text(item.notes)
            }
            for attack in hero.attacks where !(attack.description ?? "").isEmpty { writer.subheading(attack.name); writer.text(attack.description ?? "") }
        }
        if options.spellDescriptions {
            writer.beginPage("SPELL REFERENCE")
            for spell in hero.spells.sorted(by:{ $0.level == $1.level ? $0.name < $1.name:$0.level < $1.level }) {
                writer.subheading(spell.name+" - "+(spell.level == 0 ? "Cantrip":"Level \(spell.level)"))
                writer.text("\(spell.school) | \(spell.time) | \(spell.range) | \(spell.duration) | \(spell.components)",size:8)
                writer.text(spell.text)
                for roll in spell.rolls ?? [] { writer.text(roll.name+": "+roll.expression) }
            }
        }
        if options.creatures,let creatures = hero.creatures,!creatures.isEmpty {
            writer.beginPage("CREATURES")
            for creature in creatures {
                writer.section(creature.name+" - "+(creature.isActive ? "Active":"Inactive"))
                writer.text("\(creature.kind) | \(creature.type) | HP \(creature.hp)/\(creature.maximumHP) | AC \(creature.ac) | Speed \(creature.speed) ft")
                if options.featureDescriptions { writer.text(creature.description) }
                for attack in creature.attacks { writer.subheading(attack.name+" | "+(attack.timing ?? .action).rawValue); writer.text((attack.resolution == .damage ? "":"To hit "+signed(attack.bonus)+" | ")+"Damage "+attack.damage); if options.featureDescriptions { writer.text(attack.description ?? "") } }
                for trait in creature.traits ?? [] { writer.subheading(trait.name); if options.featureDescriptions { writer.text(trait.text) } }
            }
        }
        if options.journal {
            writer.beginPage("JOURNAL")
            if let entries = hero.journalEntries,!entries.isEmpty { for entry in entries { writer.section(entry.title); writer.text(entry.description) } }
            else { writer.text(hero.notes.isEmpty ? "No journal entries recorded.":hero.notes) }
        }
        writer.finish(); context.closePDF()
        let rawData = output as Data
        if writer.formFields.isEmpty { return rawData }
        guard let document = PDFDocument(data:rawData) else { return rawData }
        writer.attachFormFields(to:document)
        let savedData = document.dataRepresentation() ?? rawData
        return fixPDFKitDefaultAppearance(savedData)
    }

    // PDFKit serializes widget /DA strings as PDF Name tokens (/Font#2320Size#2320Tf...), causing readers to fall back to 12pt Helvetica.
    static func fixPDFKitDefaultAppearance(_ data:Data) -> Data {
        guard let text = String(data:data,encoding:.isoLatin1),
              let regex = try? NSRegularExpression(pattern:#"/DA\s+/([A-Za-z0-9._+-]+(?:#[0-9A-Fa-f]{2}[A-Za-z0-9._+-]*)+)"#) else {
            return data
        }
        let mutable = NSMutableString(string:text)
        let matches = regex.matches(in:text,range:NSRange(location:0,length:mutable.length))
        for match in matches.reversed() {
            let rawToken = mutable.substring(with:match.range(at:1))
            let decoded = rawToken
                .replacingOccurrences(of:"#2320",with:" ")
                .replacingOccurrences(of:"#20",with:" ")
                .replacingOccurrences(of:"#232F",with:"/")
                .replacingOccurrences(of:"#2F",with:"/")
            let core = "/DA (/" + decoded + ")"
            guard core.utf8.count <= match.range.length else { continue }
            let padded = core + String(repeating:" ",count:match.range.length - core.utf8.count)
            mutable.replaceCharacters(in:match.range,with:padded)
        }
        guard let patched = (mutable as String).data(using:.isoLatin1),patched.count == data.count else { return data }
        return patched
    }

    static func suggestedFilename(for heroName:String) -> String {
        let cleaned = heroName
            .components(separatedBy:CharacterSet(charactersIn:"/:\n\r"))
            .joined(separator:"-")
            .trimmingCharacters(in:.whitespacesAndNewlines)
        return (cleaned.isEmpty ? "Character" : cleaned) + " - Character sheet.pdf"
    }

    static func defaultDirectoryURL(storedPath:String,fileManager:FileManager = .default) -> URL? {
        var isDirectory:ObjCBool = false
        if !storedPath.isEmpty,
           fileManager.fileExists(atPath:storedPath,isDirectory:&isDirectory),
           isDirectory.boolValue {
            return URL(fileURLWithPath:storedPath,isDirectory:true)
        }
        return fileManager.urls(for:.documentDirectory,in:.userDomainMask).first
    }

    static func displayPath(for url:URL) -> String {
        (url.path as NSString).abbreviatingWithTildeInPath
    }

    static func export(
        hero:Hero,
        options:CharacterPDFOptions = CharacterPDFOptions(),
        to url:URL,
        reveal:([URL]) -> Void = { NSWorkspace.shared.activateFileViewerSelecting($0) }
    ) throws {
        let pdfData = try data(for:hero,options:options)
        try pdfData.write(to:url,options:.atomic)
        reveal([url])
    }
}

extension Hero {
    var pdfHitDice:String {
        if let pools = hitDicePools,!pools.isEmpty { return pools.map { "\(max(0,$0.total-$0.used))/\($0.total) d\($0.sides)" }.joined(separator:" + ") }
        return "\(max(0,level-hitDiceUsed))/\(level) d\(hitDie)"
    }
    var pdfEssentialFeatures:[String] {
        let omit=["description","languages","languages & training","specialty","suggested characteristics","multiclass features","spellcasting","expanding and replacing a spellbook","wizard subclass","ability score improvement"]
        if (featureEntries ?? []).isEmpty {
            return features.components(separatedBy:"\n\n").compactMap { $0.components(separatedBy:"\n").first }.filter { !$0.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty }
        }
        var seen=Set<String>()
        return (featureEntries ?? []).compactMap { feature in
            let name=feature.name.replacingOccurrences(of:"^Level [0-9]+: ",with:"",options:.regularExpression)
            let lower=name.lowercased()
            guard !omit.contains(lower),!lower.hasPrefix("becoming a "),!lower.hasPrefix("multiclass "),!lower.hasPrefix("optional rule:"),seen.insert(lower).inserted else { return nil }
            return name
        }
    }
    var pdfProficienciesAndLanguages:String {
        var lines:[String] = []
        var seen = Set<String>()
        let eq = equipmentTrainingGrants.map { trainingTargetName($0.target) }.filter { seen.insert($0.lowercased()).inserted }
        if !eq.isEmpty { lines.append("Armor & Weapons: " + eq.joined(separator:", ")) }
        let otherGrants = allTraining.filter { !$0.target.hasPrefix("weapon.") && !$0.target.hasPrefix("armor.") && !$0.target.hasPrefix("skill.") && !$0.target.hasPrefix("save.") }
            .map { trainingTargetName($0.target) }
            .filter { seen.insert($0.lowercased()).inserted }
        if !otherGrants.isEmpty { lines.append("Other Training: " + otherGrants.joined(separator:", ")) }
        for feature in featureEntries ?? [] {
            let lower = feature.name.lowercased()
            if lower.contains("language") || lower == "languages & training" {
                let text = feature.text.trimmingCharacters(in:.whitespacesAndNewlines)
                if !text.isEmpty { lines.append(text) }
            }
        }
        for fact in (ancestryFacts ?? []) + (backgroundFacts ?? []) where ["languages","proficiency","tool","tools"].contains(fact.name.lowercased()) {
            let text = fact.readable.trimmingCharacters(in:.whitespacesAndNewlines)
            if !text.isEmpty && seen.insert(text.lowercased()).inserted { lines.append(text) }
        }
        return lines.joined(separator:"\n")
    }
}

struct PDFFormFieldSpec {
    enum Kind {
        case text(value:String,size:CGFloat,weight:NSFont.Weight,serif:Bool,align:NSTextAlignment,color:NSColor,multiline:Bool)
        case checkBox(checked:Bool)
    }
    let pageIndex:Int
    let name:String
    let rect:CGRect
    let kind:Kind
}

final class PDFSheetWriter {
    let context:CGContext; let size:CGSize; let name:String; let fillable:Bool
    var margin:CGFloat = 36
    var columnWidth:CGFloat?
    var y:CGFloat = 0; var page = 0; var topic = ""
    var runningHeader = true
    var formFields:[PDFFormFieldSpec] = []
    var width:CGFloat { columnWidth ?? size.width-2*margin }
    var bottom:CGFloat { size.height-42 }
    init(context:CGContext,size:CGSize,name:String,fillable:Bool = false) { self.context=context; self.size=size; self.name=name; self.fillable=fillable }
    func beginPage(_ heading:String,runningHeader:Bool = true) {
        if page > 0 { endPage() }
        self.runningHeader = runningHeader
        topic = heading; page += 1; context.beginPDFPage(nil)
        context.saveGState(); context.translateBy(x:0,y:size.height); context.scaleBy(x:1,y:-1)
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(cgContext:context,flipped:true)
        if runningHeader {
            draw("DRAKEBOUND  /  "+heading,in:CGRect(x:margin,y:22,width:width,height:15),size:8,bold:true,color:.darkGray)
            y = 48
        } else {
            y = 24
        }
    }
    func endPage() {
        if runningHeader {
            draw(name,in:CGRect(x:margin,y:size.height-25,width:width-55,height:13),size:8,color:.gray)
            draw("\(page)",in:CGRect(x:size.width-margin-40,y:size.height-25,width:40,height:13),size:8,color:.gray)
        } else {
            let footY = size.height - 20
            draw("DRAKEBOUND  ·  " + topic,in:CGRect(x:24,y:footY,width:size.width-90,height:11),size:6.5,color:NSColor(calibratedWhite:0.48,alpha:1))
            draw("Page \(page)",in:CGRect(x:size.width-74,y:footY,width:50,height:11),size:6.5,color:NSColor(calibratedWhite:0.48,alpha:1))
        }
        NSGraphicsContext.restoreGraphicsState(); context.restoreGState(); context.endPDFPage()
    }
    func finish() { endPage() }
    func ensure(_ h:CGFloat) { if y+h > bottom { beginPage(topic,runningHeader:runningHeader) } }
    func gap(_ h:CGFloat) { y += h }
    func columns(left:()->Void,right:()->Void) {
        ensure(410)
        let top = y; let originalMargin = margin
        let w = (width-14)/2
        columnWidth = w; left(); let leftBottom = y
        y = top; margin = originalMargin+w+14; right()
        y = max(y,leftBottom); margin = originalMargin; columnWidth = nil
    }
    func attrs(_ size:CGFloat,_ bold:Bool = false,_ color:NSColor = .black) -> [NSAttributedString.Key:Any] {
        let p = NSMutableParagraphStyle(); p.lineBreakMode = .byWordWrapping; p.lineSpacing = 2
        return [.font:bold ? NSFont.boldSystemFont(ofSize:size):NSFont.systemFont(ofSize:size),.foregroundColor:color,.paragraphStyle:p]
    }
    func draw(_ text:String,in rect:CGRect,size:CGFloat = 9,bold:Bool = false,color:NSColor = .black) { (text as NSString).draw(with:rect,options:[.usesLineFragmentOrigin,.usesFontLeading],attributes:attrs(size,bold,color)) }
    func height(_ text:String,width:CGFloat,size:CGFloat = 9,bold:Bool = false) -> CGFloat { ceil((text as NSString).boundingRect(with:NSSize(width:width,height:100000),options:[.usesLineFragmentOrigin,.usesFontLeading],attributes:attrs(size,bold)).height) }
    // TextKit returns complete glyph lines that fit; even very long notes continue without truncation.
    func text(_ text:String,size fontSize:CGFloat = 9,bold:Bool = false) {
        guard !text.isEmpty else { return }
        var remainder = text
        while !remainder.isEmpty {
            ensure(fontSize+9)
            let storage = NSTextStorage(string:remainder,attributes:attrs(fontSize,bold))
            let layout = NSLayoutManager(); storage.addLayoutManager(layout)
            let container = NSTextContainer(size:NSSize(width:width,height:bottom-y-4)); container.lineFragmentPadding = 0; layout.addTextContainer(container)
            let glyphs = layout.glyphRange(for:container)
            guard glyphs.length > 0 else { beginPage(topic,runningHeader:runningHeader); continue }
            layout.drawBackground(forGlyphRange:glyphs,at:NSPoint(x:margin,y:y)); layout.drawGlyphs(forGlyphRange:glyphs,at:NSPoint(x:margin,y:y))
            let chars = layout.characterRange(forGlyphRange:glyphs,actualGlyphRange:nil)
            y += ceil(layout.usedRect(for:container).height)+5
            remainder = (remainder as NSString).substring(from:NSMaxRange(chars))
            if !remainder.isEmpty { beginPage(topic,runningHeader:runningHeader) }
        }
    }
    func section(_ title:String) {
        ensure(65); y += 9
        NSColor(calibratedWhite:0.91,alpha:1).setFill(); NSBezierPath(roundedRect:CGRect(x:margin,y:y,width:width,height:23),xRadius:3,yRadius:3).fill()
        draw(title.uppercased(),in:CGRect(x:margin+8,y:y+5,width:width-16,height:18),size:10,bold:true); y += 31
    }
    func subheading(_ title:String) { ensure(55); y += 6; text(title,size:10,bold:true) }
    func tiles(_ values:[(String,String)]) {
        ensure(56); let cell = width/CGFloat(values.count)
        for (i,value) in values.enumerated() {
            let x = margin+CGFloat(i)*cell
            NSColor.lightGray.setStroke(); NSBezierPath(roundedRect:CGRect(x:x,y:y,width:cell-6,height:48),xRadius:4,yRadius:4).stroke()
            draw(value.0,in:CGRect(x:x+8,y:y+6,width:cell-20,height:12),size:7,bold:true,color:.darkGray)
            draw(value.1,in:CGRect(x:x+8,y:y+21,width:cell-20,height:24),size:15,bold:true)
        }; y += 56
    }
    func table(headers:[String],widths:[CGFloat],rows:[[String]]) {
        func row(_ values:[String],header:Bool) {
            let h = max(16,zip(values,widths).map { height($0.0,width:width*$0.1-12,size:9,bold:header)+3 }.max() ?? 21)
            ensure(h)
            var x = margin
            for (i,value) in values.enumerated() {
                let w = width*widths[i]
                (header ? NSColor(calibratedWhite:0.93,alpha:1):NSColor.white).setFill(); NSBezierPath(rect:CGRect(x:x,y:y,width:w,height:h)).fill()
                NSColor(calibratedWhite:0.8,alpha:1).setStroke(); let border=NSBezierPath(rect:CGRect(x:x,y:y,width:w,height:h)); border.lineWidth=0.4; border.stroke()
                draw(value,in:CGRect(x:x+6,y:y+2,width:w-12,height:h-3),bold:header); x += w
            }; y += h
        }
        row(headers,header:true)
        for values in rows {
            let needed = max(16,zip(values,widths).map { height($0.0,width:width*$0.1-12)+3 }.max() ?? 21)
            if y+needed > bottom { beginPage(topic,runningHeader:runningHeader); row(headers,header:true) }
            if needed > bottom-80 { for (i,value) in values.enumerated() { subheading(headers[i]); text(value) } }
            else { row(values,header:false) }
        }; y += 5
    }
}

// MARK: - Classic 3-Page Sheet Rendering

extension PDFSheetWriter {
    var classicInk:NSColor { NSColor(calibratedWhite:0.13,alpha:1) }
    var classicMuted:NSColor { NSColor(calibratedWhite:0.42,alpha:1) }
    var classicTray:NSColor { NSColor(calibratedRed:0.93,green:0.92,blue:0.90,alpha:1) }
    var classicHeaderFill:NSColor { NSColor(calibratedRed:0.95,green:0.94,blue:0.92,alpha:1) }
    var classicLine:NSColor { NSColor(calibratedWhite:0.20,alpha:1) }
    var classicRule:NSColor { NSColor(calibratedWhite:0.78,alpha:1) }

    func chamferPath(_ rect:CGRect,cut:CGFloat = 5) -> NSBezierPath {
        let c = min(cut,rect.width/4,rect.height/4)
        let p = NSBezierPath()
        p.move(to:NSPoint(x:rect.minX+c,y:rect.minY))
        p.line(to:NSPoint(x:rect.maxX-c,y:rect.minY))
        p.line(to:NSPoint(x:rect.maxX,y:rect.minY+c))
        p.line(to:NSPoint(x:rect.maxX,y:rect.maxY-c))
        p.line(to:NSPoint(x:rect.maxX-c,y:rect.maxY))
        p.line(to:NSPoint(x:rect.minX+c,y:rect.maxY))
        p.line(to:NSPoint(x:rect.minX,y:rect.maxY-c))
        p.line(to:NSPoint(x:rect.minX,y:rect.minY+c))
        p.close()
        return p
    }

    func drawClassicFrame(_ rect:CGRect,fill:NSColor? = .white,cut:CGFloat = 5,lineWidth:CGFloat = 1.0,double:Bool = false) {
        let outer = chamferPath(rect,cut:cut)
        if let fill { fill.setFill(); outer.fill() }
        classicLine.setStroke(); outer.lineWidth = lineWidth; outer.stroke()
        if double {
            let inner = chamferPath(rect.insetBy(dx:2.4,dy:2.4),cut:max(2,cut-1.5))
            classicMuted.setStroke(); inner.lineWidth = 0.5; inner.stroke()
        }
        // Subtle corner ticks evoke classic engraved sheet borders.
        let r = rect
        let d:CGFloat = 2.0
        for pt in [NSPoint(x:r.minX+cut*0.5,y:r.minY+cut*0.5),NSPoint(x:r.maxX-cut*0.5,y:r.minY+cut*0.5),NSPoint(x:r.minX+cut*0.5,y:r.maxY-cut*0.5),NSPoint(x:r.maxX-cut*0.5,y:r.maxY-cut*0.5)] {
            let dot = NSBezierPath(ovalIn:CGRect(x:pt.x-d/2,y:pt.y-d/2,width:d,height:d))
            classicLine.setFill(); dot.fill()
        }
    }

    func classicFont(size:CGFloat,weight:NSFont.Weight,serif:Bool) -> NSFont {
        if serif {
            return NSFont(name:weight == .bold ? "Georgia-Bold":"Georgia",size:size) ?? (weight == .bold ? NSFont.boldSystemFont(ofSize:size):NSFont.systemFont(ofSize:size))
        }
        return NSFont.systemFont(ofSize:size,weight:weight)
    }

    func drawClassicText(_ text:String,in rect:CGRect,size:CGFloat,weight:NSFont.Weight = .regular,serif:Bool = false,align:NSTextAlignment = .left,color:NSColor? = nil,singleLine:Bool = false) {
        guard !text.isEmpty else { return }
        let font = classicFont(size:size,weight:weight,serif:serif)
        let p = NSMutableParagraphStyle()
        p.alignment = align
        p.lineBreakMode = singleLine ? .byTruncatingTail:.byWordWrapping
        p.lineSpacing = singleLine ? 0:1.2
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect:rect).addClip()
        let attrs:[NSAttributedString.Key:Any] = [.font:font,.foregroundColor:color ?? classicInk,.paragraphStyle:p]
        if singleLine {
            let measured = (text as NSString).size(withAttributes:attrs)
            let dy = max(0,(rect.height - measured.height)/2)
            (text as NSString).draw(in:CGRect(x:rect.minX,y:rect.minY+dy,width:rect.width,height:rect.height-dy),withAttributes:attrs)
        } else {
            (text as NSString).draw(with:rect,options:[.usesLineFragmentOrigin,.usesFontLeading],attributes:attrs)
        }
        NSGraphicsContext.restoreGraphicsState()
    }

    func drawFieldText(_ text:String,fieldName:String,in rect:CGRect,size:CGFloat,weight:NSFont.Weight = .regular,serif:Bool = false,align:NSTextAlignment = .left,color:NSColor? = nil,singleLine:Bool = false) {
        guard fillable else {
            drawClassicText(text,in:rect,size:size,weight:weight,serif:serif,align:align,color:color,singleLine:singleLine)
            return
        }
        let targetRect:CGRect
        if singleLine {
            let lineH = max(size + 5.0,min(rect.height,size * 1.45))
            let fy = rect.minY + max(0,(rect.height - lineH)/2)
            targetRect = CGRect(x:rect.minX,y:fy,width:rect.width,height:lineH)
        } else {
            targetRect = rect
        }
        formFields.append(PDFFormFieldSpec(
            pageIndex:max(0,page - 1),
            name:fieldName,
            rect:targetRect,
            kind:.text(value:text,size:size,weight:weight,serif:serif,align:align,color:color ?? classicInk,multiline:!singleLine)
        ))
    }

    func drawFieldCheck(fieldName:String,center:NSPoint,radius:CGFloat,rank:Int) {
        drawIndicatorCircle(center:center,radius:radius,rank:fillable ? (rank >= 2 ? 2:0):rank,emptyInner:fillable && rank >= 2)
        guard fillable else { return }
        let side = max(7.2,min(10.0,radius * 2.8))
        formFields.append(PDFFormFieldSpec(
            pageIndex:max(0,page - 1),
            name:fieldName,
            rect:CGRect(x:center.x - side/2,y:center.y - side/2,width:side,height:side),
            kind:.checkBox(checked:rank >= 1)
        ))
    }

    func attachFormFields(to document:PDFDocument) {
        let zeroBorder = PDFBorder()
        zeroBorder.lineWidth = 0
        for spec in formFields {
            guard spec.pageIndex < document.pageCount, let pdfPage = document.page(at:spec.pageIndex) else { continue }
            let pdfRect = CGRect(x:spec.rect.minX,y:size.height - spec.rect.maxY,width:spec.rect.width,height:spec.rect.height)
            let annotation = PDFAnnotation(bounds:pdfRect,forType:.widget,withProperties:nil)
            switch spec.kind {
            case .text(let value,let fontSize,let weight,let serif,let align,let color,let multiline):
                annotation.widgetFieldType = .text
                annotation.fieldName = spec.name
                annotation.backgroundColor = .clear
                annotation.border = zeroBorder
                let widgetFont:NSFont
                if serif {
                    widgetFont = classicFont(size:fontSize,weight:weight,serif:true)
                } else {
                    let fname = (weight == .bold || weight == .semibold) ? "Helvetica-Bold":"Helvetica"
                    widgetFont = NSFont(name:fname,size:fontSize) ?? classicFont(size:fontSize,weight:weight,serif:false)
                }
                annotation.font = widgetFont
                annotation.fontColor = color
                annotation.alignment = align
                annotation.isMultiline = multiline
                annotation.widgetStringValue = value
            case .checkBox(let checked):
                annotation.widgetFieldType = .button
                annotation.widgetControlType = .checkBoxControl
                annotation.fieldName = spec.name
                annotation.backgroundColor = .clear
                annotation.border = zeroBorder
                annotation.fontColor = classicInk
                annotation.buttonWidgetState = checked ? .onState:.offState
            }
            pdfPage.addAnnotation(annotation)
        }
    }

    func drawBoxBottomTitle(_ title:String,in rect:CGRect) {
        let titleSize:CGFloat = rect.width < 85 ? 5.3 : 6.2
        drawClassicText(title.uppercased(),in:CGRect(x:rect.minX+4,y:rect.maxY-12.5,width:rect.width-8,height:10),size:titleSize,weight:.bold,align:.center,color:classicInk,singleLine:true)
    }

    func drawRuledLines(in rect:CGRect,spacing:CGFloat = 13.5,topOffset:CGFloat = 4,bottomReserve:CGFloat = 14) {
        var ly = rect.minY + topOffset + spacing
        classicRule.setStroke()
        while ly < rect.maxY - bottomReserve {
            let line = NSBezierPath()
            line.lineWidth = 0.45
            line.move(to:NSPoint(x:rect.minX+8,y:ly))
            line.line(to:NSPoint(x:rect.maxX-8,y:ly))
            line.stroke()
            ly += spacing
        }
    }

    func drawBannerHeader(leftTitle:String,leftCaption:String,leftFieldName:String,rightFields:[(label:String,value:String,fieldName:String)],topY:CGFloat) -> CGFloat {
        let m:CGFloat = 24
        let fullW = size.width - 2*m
        let headerH:CGFloat = 68
        let leftW = fullW * 0.38
        let rightW = fullW - leftW - 6
        let rx = m + leftW + 6

        // Left decorative crest & nameplate ribbon
        let crestRect = CGRect(x:m+6,y:topY,width:leftW-12,height:15)
        drawClassicText("DRAKEBOUND",in:crestRect,size:8,weight:.bold,serif:true,align:.center,color:classicInk,singleLine:true)
        let ribbon = CGRect(x:m,y:topY+17,width:leftW,height:36)
        drawClassicFrame(ribbon,fill:.white,cut:6,lineWidth:1.2,double:true)
        drawFieldText(leftTitle,fieldName:leftFieldName,in:ribbon.insetBy(dx:10,dy:4),size:14,weight:.bold,serif:true,align:.center,singleLine:true)
        drawClassicText(leftCaption.uppercased(),in:CGRect(x:m+12,y:topY+55,width:leftW-24,height:10),size:6.2,weight:.bold,align:.center,color:classicMuted,singleLine:true)

        // Right 2x3 metadata grid
        let metaRect = CGRect(x:rx,y:topY+6,width:rightW,height:headerH-8)
        drawClassicFrame(metaRect,fill:.white,cut:6,lineWidth:1.1,double:true)
        let colW = (metaRect.width - 18)/3
        let rowH = (metaRect.height - 10)/2
        for (idx,field) in rightFields.prefix(6).enumerated() {
            let col = idx % 3
            let row = idx / 3
            let fx = metaRect.minX + 9 + CGFloat(col) * colW
            let fy = metaRect.minY + 5 + CGFloat(row) * rowH
            drawFieldText(field.value,fieldName:field.fieldName,in:CGRect(x:fx+2,y:fy+2,width:colW-8,height:rowH-13),size:8.5,weight:.medium,singleLine:true)
            let ruleLine = NSBezierPath()
            ruleLine.lineWidth = 0.5; classicRule.setStroke()
            ruleLine.move(to:NSPoint(x:fx+2,y:fy+rowH-10)); ruleLine.line(to:NSPoint(x:fx+colW-6,y:fy+rowH-10)); ruleLine.stroke()
            drawClassicText(field.label.uppercased(),in:CGRect(x:fx+2,y:fy+rowH-9,width:colW-8,height:8.5),size:5.6,weight:.bold,color:classicMuted,singleLine:true)
        }
        return topY + headerH + 6
    }

    func drawAbilityCard(_ rect:CGRect,name:String,code:String,modifierText:String,score:Int) {
        let cardRect = CGRect(x:rect.minX,y:rect.minY,width:rect.width,height:rect.height-8)
        drawClassicFrame(cardRect,fill:.white,cut:6,lineWidth:1.0)
        drawClassicText(name.uppercased(),in:CGRect(x:cardRect.minX+2,y:cardRect.minY+4,width:cardRect.width-4,height:9),size:5.0,weight:.bold,align:.center,singleLine:true)
        drawFieldText(modifierText,fieldName:"\(code)mod",in:CGRect(x:cardRect.minX+4,y:cardRect.minY+13,width:cardRect.width-8,height:cardRect.height-25),size:min(17,cardRect.height*0.30),weight:.bold,align:.center,singleLine:true)
        let pillW = min(cardRect.width*0.68,36.0), pillH:CGFloat = 17
        let pillRect = CGRect(x:cardRect.midX-pillW/2,y:rect.maxY-pillH,width:pillW,height:pillH)
        let pill = NSBezierPath(roundedRect:pillRect,xRadius:pillH/2,yRadius:pillH/2)
        NSColor.white.setFill(); pill.fill()
        classicLine.setStroke(); pill.lineWidth = 1.0; pill.stroke()
        drawFieldText("\(score)",fieldName:code,in:pillRect.insetBy(dx:2,dy:1),size:8.5,weight:.semibold,align:.center,singleLine:true)
    }

    func drawShieldAC(_ rect:CGRect,value:Int) {
        let p = NSBezierPath()
        let x = rect.minX, y = rect.minY, w = rect.width, h = rect.height
        p.move(to:NSPoint(x:x+w*0.10,y:y+h*0.14))
        p.curve(to:NSPoint(x:x+w*0.50,y:y+2),controlPoint1:NSPoint(x:x+w*0.26,y:y+h*0.12),controlPoint2:NSPoint(x:x+w*0.40,y:y+4))
        p.curve(to:NSPoint(x:x+w*0.90,y:y+h*0.14),controlPoint1:NSPoint(x:x+w*0.60,y:y+4),controlPoint2:NSPoint(x:x+w*0.74,y:y+h*0.12))
        p.line(to:NSPoint(x:x+w*0.92,y:y+h*0.55))
        p.curve(to:NSPoint(x:x+w*0.50,y:y+h-2),controlPoint1:NSPoint(x:x+w*0.88,y:y+h*0.80),controlPoint2:NSPoint(x:x+w*0.66,y:y+h*0.94))
        p.curve(to:NSPoint(x:x+w*0.08,y:y+h*0.55),controlPoint1:NSPoint(x:x+w*0.34,y:y+h*0.94),controlPoint2:NSPoint(x:x+w*0.12,y:y+h*0.80))
        p.close()
        NSColor.white.setFill(); p.fill()
        classicLine.setStroke(); p.lineWidth = 1.2; p.stroke()
        drawFieldText("\(value)",fieldName:"AC",in:CGRect(x:x+6,y:y+h*0.20,width:w-12,height:h*0.46),size:16,weight:.bold,align:.center,singleLine:true)
        drawClassicText("ARMOR\nCLASS",in:CGRect(x:x+6,y:y+h*0.60,width:w-12,height:h*0.28),size:5.2,weight:.bold,align:.center,color:classicMuted)
    }

    func drawIndicatorCircle(center:NSPoint,radius:CGFloat,rank:Int,emptyInner:Bool = false) {
        let outer = NSBezierPath(ovalIn:CGRect(x:center.x-radius,y:center.y-radius,width:radius*2,height:radius*2))
        NSColor.white.setFill(); outer.fill()
        classicLine.setStroke(); outer.lineWidth = 0.8; outer.stroke()
        if rank >= 1 {
            if !emptyInner {
                let innerR = rank >= 2 ? radius*0.62 : radius*0.72
                let inner = NSBezierPath(ovalIn:CGRect(x:center.x-innerR,y:center.y-innerR,width:innerR*2,height:innerR*2))
                classicInk.setFill(); inner.fill()
            }
            if rank >= 2 {
                let ring = NSBezierPath(ovalIn:CGRect(x:center.x-radius*1.28,y:center.y-radius*1.28,width:radius*2.56,height:radius*2.56))
                classicLine.setStroke(); ring.lineWidth = 0.55; ring.stroke()
            }
        }
    }

    func drawCoinBadge(_ rect:CGRect,code:String,amount:String) {
        let tagW:CGFloat = 18
        let box = CGRect(x:rect.minX+tagW-3,y:rect.minY,width:rect.width-tagW+3,height:rect.height)
        drawClassicFrame(box,fill:.white,cut:3,lineWidth:0.85)
        let tab = chamferPath(CGRect(x:rect.minX,y:rect.minY+2,width:tagW,height:rect.height-4),cut:3)
        classicHeaderFill.setFill(); tab.fill()
        classicLine.setStroke(); tab.lineWidth = 0.85; tab.stroke()
        drawClassicText(code,in:CGRect(x:rect.minX+1,y:rect.minY+2,width:tagW-2,height:rect.height-4),size:6.2,weight:.bold,align:.center,singleLine:true)
        drawFieldText(amount,fieldName:"Coin"+code,in:box.insetBy(dx:5,dy:2),size:8.5,weight:.semibold,align:.center,singleLine:true)
    }

    func drawPortraitImage(_ data:Data?,in rect:CGRect) {
        guard let data,let image = NSImage(data:data),image.size.width > 0,image.size.height > 0 else { return }
        let ratio = min(rect.width / image.size.width, rect.height / image.size.height)
        let drawSize = NSSize(width:image.size.width*ratio,height:image.size.height*ratio)
        let drawRect = CGRect(x:rect.midX - drawSize.width/2,y:rect.midY - drawSize.height/2,width:drawSize.width,height:drawSize.height)
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect:rect).addClip()
        // Context is vertically flipped (origin top-left), so draw upright using respectFlipped.
        image.draw(in:drawRect,from:.zero,operation:.sourceOver,fraction:1.0,respectFlipped:true,hints:nil)
        NSGraphicsContext.restoreGraphicsState()
    }

    func classicPage1(_ hero:Hero) -> [String] {
        let m:CGFloat = 24
        let fullW = size.width - 2*m
        let contentTop = drawBannerHeader(
            leftTitle:hero.name,
            leftCaption:"Character Name",
            leftFieldName:"CharacterName",
            rightFields:[
                ("Class & Level","\(hero.characterClass) (Lv \(hero.level))","ClassLevel"),
                ("Background",hero.background,"Background"),
                ("Player Name",hero.playerName ?? "","PlayerName"),
                ("Race / Ancestry",hero.ancestry,"Race"),
                ("Alignment",hero.alignment,"Alignment"),
                ("Experience Points",hero.experiencePoints ?? "","ExperiencePoints")
            ],
            topY:22
        )
        let endY = size.height - 26
        let bodyH = endY - contentTop
        let colGap:CGFloat = 10
        let leftColW = fullW * 0.33
        let midColW = fullW * 0.33
        let rightColW = fullW - leftColW - midColW - 2*colGap
        let midX = m + leftColW + colGap
        let rightX = midX + midColW + colGap

        // --- LEFT COLUMN: Abilities, Saves, Skills, Passive Perception, Proficiencies ---
        let profH = max(92.0,bodyH * 0.19)
        let passiveH:CGFloat = 24
        let upperLeftH = bodyH - profH - passiveH - 12
        let abilityStripW:CGFloat = 58
        let skillColX = m + abilityStripW + 6
        let skillColW = leftColW - abilityStripW - 6

        // Ability score cards in shaded vertical tray
        let abilityTray = CGRect(x:m,y:contentTop,width:abilityStripW,height:upperLeftH)
        let trayPath = NSBezierPath(roundedRect:abilityTray,xRadius:6,yRadius:6)
        classicTray.setFill(); trayPath.fill()
        let cardGap:CGFloat = 5
        let cardH = (upperLeftH - 12 - 5*cardGap) / 6
        let abilityCodes = ["STR","DEX","CON","INT","WIS","CHA"]
        for i in 0..<6 {
            let cy = abilityTray.minY + 6 + CGFloat(i)*(cardH+cardGap)
            drawAbilityCard(
                CGRect(x:m+4,y:cy,width:abilityStripW-8,height:cardH),
                name:abilities[i],
                code:abilityCodes[i],
                modifierText:signed(hero.modifier(i)),
                score:hero.effectiveScore(i)
            )
        }

        // Inspiration & Proficiency Bonus
        let inspRect = CGRect(x:skillColX,y:contentTop,width:skillColW,height:24)
        let profRect = CGRect(x:skillColX,y:contentTop+29,width:skillColW,height:24)
        for (idx,(rect,label)) in [(inspRect,"Inspiration"),(profRect,"Proficiency Bonus")].enumerated() {
            let strip = CGRect(x:rect.minX+12,y:rect.minY+2,width:rect.width-12,height:rect.height-4)
            drawClassicFrame(strip,fill:.white,cut:4,lineWidth:0.9)
            drawClassicText(label.uppercased(),in:CGRect(x:strip.minX+14,y:strip.minY,width:strip.width-16,height:strip.height),size:5.8,weight:.bold,singleLine:true)
            let badgeRect = CGRect(x:rect.minX,y:rect.minY,width:rect.height,height:rect.height)
            let oval = NSBezierPath(ovalIn:badgeRect)
            NSColor.white.setFill(); oval.fill(); classicLine.setStroke(); oval.lineWidth = 1.0; oval.stroke()
            if idx == 0 {
                if fillable {
                    let checkSide:CGFloat = 12
                    formFields.append(PDFFormFieldSpec(
                        pageIndex:max(0,page - 1),
                        name:"Inspiration",
                        rect:CGRect(x:badgeRect.midX-checkSide/2,y:badgeRect.midY-checkSide/2,width:checkSide,height:checkSide),
                        kind:.checkBox(checked:hero.inspiration)
                    ))
                } else if hero.inspiration {
                    drawClassicText("★",in:badgeRect,size:10,weight:.bold,align:.center,singleLine:true)
                }
            } else {
                drawFieldText(signed(hero.proficiency),fieldName:"ProfBonus",in:badgeRect.insetBy(dx:2,dy:2),size:9.5,weight:.bold,align:.center,singleLine:true)
            }
        }

        // Saving Throws
        let savesY = contentTop + 58
        let savesH = max(84.0,upperLeftH * 0.23)
        let savesRect = CGRect(x:skillColX,y:savesY,width:skillColW,height:savesH)
        drawClassicFrame(savesRect,fill:.white,cut:5,lineWidth:0.95)
        let saveRowH = (savesH - 18) / 6.0
        for i in 0..<6 {
            let ry = savesRect.minY + 4 + CGFloat(i)*saveRowH
            drawFieldCheck(fieldName:"CheckSave"+abilityCodes[i],center:NSPoint(x:savesRect.minX+10,y:ry+saveRowH/2),radius:3.2,rank:hero.isSaveProficient(i) ? 1:0)
            let val = signed(hero.saveBonus(i)+hero.testPenalty)
            drawFieldText(val,fieldName:"Save"+abilityCodes[i],in:CGRect(x:savesRect.minX+16,y:ry,width:20,height:saveRowH),size:7.5,weight:.semibold,align:.center,singleLine:true)
            let u = NSBezierPath(); u.lineWidth = 0.45; classicRule.setStroke()
            u.move(to:NSPoint(x:savesRect.minX+17,y:ry+saveRowH-1.5)); u.line(to:NSPoint(x:savesRect.minX+35,y:ry+saveRowH-1.5)); u.stroke()
            drawClassicText(abilities[i],in:CGRect(x:savesRect.minX+38,y:ry,width:savesRect.width-42,height:saveRowH),size:7.4,singleLine:true)
        }
        drawBoxBottomTitle("Saving Throws",in:savesRect)

        // Skills (all 18)
        let skillsY = savesRect.maxY + 6
        let skillsH = abilityTray.maxY - skillsY
        let skillsRect = CGRect(x:skillColX,y:skillsY,width:skillColW,height:skillsH)
        drawClassicFrame(skillsRect,fill:.white,cut:5,lineWidth:0.95)
        let skillRowH = (skillsH - 18) / CGFloat(skills.count)
        for (idx,skill) in skills.enumerated() {
            let ry = skillsRect.minY + 4 + CGFloat(idx)*skillRowH
            let rank = hero.effectiveSkillRank(skill.0)
            let slug = skill.0.replacingOccurrences(of:" ",with:"")
            drawFieldCheck(fieldName:"CheckSkill"+slug,center:NSPoint(x:skillsRect.minX+10,y:ry+skillRowH/2),radius:2.9,rank:rank)
            let bonusText = signed(hero.skillBonus(skill.0,skill.1)+hero.testPenalty)
            drawFieldText(bonusText,fieldName:"Skill"+slug,in:CGRect(x:skillsRect.minX+15,y:ry,width:18,height:skillRowH),size:7.0,weight:rank > 0 ? .bold:.regular,align:.center,singleLine:true)
            let u = NSBezierPath(); u.lineWidth = 0.45; classicRule.setStroke()
            u.move(to:NSPoint(x:skillsRect.minX+16,y:ry+skillRowH-1.2)); u.line(to:NSPoint(x:skillsRect.minX+32,y:ry+skillRowH-1.2)); u.stroke()
            let ab = String(abilities[skill.1].prefix(3))
            drawClassicText("\(skill.0) (\(ab))",in:CGRect(x:skillsRect.minX+35,y:ry,width:skillsRect.width-39,height:skillRowH),size:6.8,weight:rank > 0 ? .medium:.regular,singleLine:true)
        }
        drawBoxBottomTitle("Skills",in:skillsRect)

        // Passive Wisdom (Perception)
        let passiveY = abilityTray.maxY + 6
        let passiveRect = CGRect(x:m,y:passiveY,width:leftColW,height:passiveH)
        let passiveStrip = CGRect(x:m+14,y:passiveY+2,width:leftColW-14,height:passiveH-4)
        drawClassicFrame(passiveStrip,fill:.white,cut:4,lineWidth:0.95)
        drawClassicText("PASSIVE WISDOM (PERCEPTION)",in:CGRect(x:passiveStrip.minX+18,y:passiveStrip.minY,width:passiveStrip.width-22,height:passiveStrip.height),size:6.0,weight:.bold,singleLine:true)
        let passiveBadge = NSBezierPath(ovalIn:CGRect(x:m,y:passiveY,width:28,height:passiveH))
        NSColor.white.setFill(); passiveBadge.fill(); classicLine.setStroke(); passiveBadge.lineWidth = 1.0; passiveBadge.stroke()
        drawFieldText("\(hero.passivePerception)",fieldName:"PassivePerception",in:CGRect(x:m+2,y:passiveY+2,width:24,height:passiveH-4),size:10,weight:.bold,align:.center,singleLine:true)

        // Other Proficiencies & Languages
        let profBox = CGRect(x:m,y:passiveRect.maxY+6,width:leftColW,height:endY-(passiveRect.maxY+6))
        drawClassicFrame(profBox,fill:.white,cut:5,lineWidth:0.95)
        let profText = hero.pdfProficienciesAndLanguages
        if profText.isEmpty {
            drawRuledLines(in:profBox,spacing:13)
        }
        drawFieldText(profText,fieldName:"ProficienciesLang",in:CGRect(x:profBox.minX+7,y:profBox.minY+5,width:profBox.width-14,height:profBox.height-19),size:7.3)
        drawBoxBottomTitle("Other Proficiencies & Languages",in:profBox)

        // --- MIDDLE COLUMN: Combat Tray, Attacks & Spellcasting, Equipment ---
        let combatH = min(230.0,bodyH * 0.32)
        let combatTray = CGRect(x:midX,y:contentTop,width:midColW,height:combatH)
        let cTrayPath = NSBezierPath(roundedRect:combatTray,xRadius:7,yRadius:7)
        classicTray.setFill(); cTrayPath.fill()

        let pad:CGFloat = 7
        let innerMidW = midColW - 2*pad
        let topStatH:CGFloat = 48
        let statCellW = (innerMidW - 10) / 3
        drawShieldAC(CGRect(x:midX+pad,y:contentTop+pad,width:statCellW,height:topStatH),value:hero.armorClass)
        for (idx,(title,fieldName,val)) in [("Initiative","Initiative",signed(hero.initiative+hero.testPenalty)),("Speed","Speed","\(hero.movement) ft")].enumerated() {
            let bx = midX + pad + CGFloat(idx+1)*(statCellW+5)
            let box = CGRect(x:bx,y:contentTop+pad+2,width:statCellW,height:topStatH-4)
            drawClassicFrame(box,fill:.white,cut:5,lineWidth:1.0)
            drawFieldText(val,fieldName:fieldName,in:CGRect(x:box.minX+3,y:box.minY+4,width:box.width-6,height:box.height-16),size:13,weight:.bold,align:.center,singleLine:true)
            drawBoxBottomTitle(title,in:box)
        }

        let hpTop = contentTop + pad + topStatH + 5
        let hpH = max(50.0,(combatH - topStatH - 2*pad - 15) * 0.42)
        let hpBox = CGRect(x:midX+pad,y:hpTop,width:innerMidW,height:hpH)
        drawClassicFrame(hpBox,fill:.white,cut:5,lineWidth:1.0)
        drawClassicText("Hit Point Maximum",in:CGRect(x:hpBox.minX+8,y:hpBox.minY+4,width:68,height:10),size:7.0,weight:.medium,color:classicMuted,singleLine:true)
        drawFieldText("\(hero.maximumHP)",fieldName:"HPMax",in:CGRect(x:hpBox.minX+78,y:hpBox.minY+3,width:hpBox.width-86,height:11),size:7.6,weight:.semibold,color:classicInk,singleLine:true)
        let hpRule = NSBezierPath(); hpRule.lineWidth = 0.45; classicRule.setStroke()
        hpRule.move(to:NSPoint(x:hpBox.minX+78,y:hpBox.minY+14)); hpRule.line(to:NSPoint(x:hpBox.maxX-8,y:hpBox.minY+14)); hpRule.stroke()
        drawFieldText("\(hero.hp)",fieldName:"HPCurrent",in:CGRect(x:hpBox.minX+8,y:hpBox.minY+15,width:hpBox.width-16,height:hpH-27),size:17,weight:.bold,align:.center,singleLine:true)
        drawBoxBottomTitle("Current Hit Points",in:hpBox)

        let tempH = max(34.0,(combatH - topStatH - 2*pad - 15) * 0.28)
        let tempBox = CGRect(x:midX+pad,y:hpBox.maxY+4,width:innerMidW,height:tempH)
        drawClassicFrame(tempBox,fill:.white,cut:5,lineWidth:0.95)
        drawFieldText(hero.tempHP > 0 ? "\(hero.tempHP)":"",fieldName:"TempHP",in:CGRect(x:tempBox.minX+8,y:tempBox.minY+4,width:tempBox.width-16,height:tempH-16),size:12,weight:.semibold,align:.center,singleLine:true)
        drawBoxBottomTitle("Temporary Hit Points",in:tempBox)

        let hdTop = tempBox.maxY + 4
        let hdH = combatTray.maxY - pad - hdTop
        let halfW = (innerMidW - 5)/2
        let hdBox = CGRect(x:midX+pad,y:hdTop,width:halfW,height:hdH)
        drawClassicFrame(hdBox,fill:.white,cut:4,lineWidth:0.95)
        drawClassicText("Total",in:CGRect(x:hdBox.minX+6,y:hdBox.minY+3,width:22,height:9),size:6.2,color:classicMuted,singleLine:true)
        drawFieldText("\(hero.level)d\(hero.hitDie)",fieldName:"HitDiceTotal",in:CGRect(x:hdBox.minX+28,y:hdBox.minY+2.5,width:hdBox.width-34,height:10),size:6.8,weight:.medium,color:classicInk,singleLine:true)
        drawFieldText(hero.pdfHitDice,fieldName:"HitDice",in:CGRect(x:hdBox.minX+6,y:hdBox.minY+12,width:hdBox.width-12,height:hdH-23),size:8.5,weight:.semibold,align:.center,singleLine:true)
        drawBoxBottomTitle("Hit Dice",in:hdBox)

        let dsBox = CGRect(x:hdBox.maxX+5,y:hdTop,width:halfW,height:hdH)
        drawClassicFrame(dsBox,fill:.white,cut:4,lineWidth:0.95)
        let dsRowH = max(10.0,(hdH - 15)/2)
        for (rIdx,(lbl,prefix,count)) in [("SUCCESSES","DeathSuccess",hero.deathSuccesses),("FAILURES","DeathFail",hero.deathFailures)].enumerated() {
            let ry = dsBox.minY + 3 + CGFloat(rIdx)*dsRowH
            drawClassicText(lbl,in:CGRect(x:dsBox.minX+5,y:ry,width:38,height:dsRowH),size:5.2,weight:.bold,color:classicMuted,singleLine:true)
            for c in 0..<3 {
                let cx = dsBox.minX + 46 + CGFloat(c)*12
                let cy = ry + dsRowH/2
                if c > 0 {
                    let link = NSBezierPath(); link.lineWidth = 0.7; classicLine.setStroke()
                    link.move(to:NSPoint(x:cx-9,y:cy)); link.line(to:NSPoint(x:cx-3,y:cy)); link.stroke()
                }
                drawFieldCheck(fieldName:"\(prefix)\(c+1)",center:NSPoint(x:cx,y:cy),radius:3.0,rank:c < count ? 1:0)
            }
        }
        drawBoxBottomTitle("Death Saves",in:dsBox)

        // Attacks & Spellcasting
        let atkY = combatTray.maxY + 7
        let atkH = max(165.0,(endY - atkY) * 0.45)
        let atkBox = CGRect(x:midX,y:atkY,width:midColW,height:atkH)
        drawClassicFrame(atkBox,fill:.white,cut:5,lineWidth:0.95)
        let atkInner = atkBox.insetBy(dx:7,dy:6)
        let c1W = atkInner.width * 0.37, c2W = atkInner.width * 0.20, c3W = atkInner.width - c1W - c2W - 6
        drawClassicText("NAME",in:CGRect(x:atkInner.minX,y:atkInner.minY,width:c1W,height:10),size:5.5,weight:.bold,color:classicMuted,singleLine:true)
        drawClassicText("ATK BONUS",in:CGRect(x:atkInner.minX+c1W+2,y:atkInner.minY,width:c2W+2,height:10),size:5.2,weight:.bold,align:.center,color:classicMuted,singleLine:true)
        drawClassicText("DAMAGE/TYPE",in:CGRect(x:atkInner.minX+c1W+c2W+6,y:atkInner.minY,width:c3W,height:10),size:5.5,weight:.bold,color:classicMuted,singleLine:true)
        let readyAttacks = hero.readyAttacks
        let maxAtkRows = max(3,Int((atkH - 42) / 16))
        let rowCount = min(maxAtkRows,max(3,readyAttacks.count))
        var ay = atkInner.minY + 12
        for idx in 0..<rowCount {
            let rowRect = CGRect(x:atkInner.minX,y:ay,width:atkInner.width,height:14)
            let pill1 = NSBezierPath(roundedRect:CGRect(x:atkInner.minX,y:ay,width:c1W,height:13),xRadius:2,yRadius:2)
            let pill2 = NSBezierPath(roundedRect:CGRect(x:atkInner.minX+c1W+3,y:ay,width:c2W,height:13),xRadius:2,yRadius:2)
            let pill3 = NSBezierPath(roundedRect:CGRect(x:atkInner.minX+c1W+c2W+6,y:ay,width:c3W,height:13),xRadius:2,yRadius:2)
            classicHeaderFill.setFill(); pill1.fill(); pill2.fill(); pill3.fill()
            let atkName = idx < readyAttacks.count ? readyAttacks[idx].name : ""
            let atkBonus = idx < readyAttacks.count ? signed(hero.attackBonus(readyAttacks[idx])+hero.testPenalty) : ""
            let atkDamage = idx < readyAttacks.count ? hero.expression(readyAttacks[idx].damage,bonus:hero.damageBonus(readyAttacks[idx]),targets:hero.attackTargets(readyAttacks[idx],damage:true)) + " " + readyAttacks[idx].type : ""
            drawFieldText(atkName,fieldName:"AtkName\(idx+1)",in:CGRect(x:rowRect.minX+3,y:ay,width:c1W-6,height:13),size:7.2,weight:.semibold,singleLine:true)
            drawFieldText(atkBonus,fieldName:"AtkBonus\(idx+1)",in:CGRect(x:atkInner.minX+c1W+3,y:ay,width:c2W,height:13),size:7.2,weight:.bold,align:.center,singleLine:true)
            drawFieldText(atkDamage,fieldName:"AtkDamage\(idx+1)",in:CGRect(x:atkInner.minX+c1W+c2W+9,y:ay,width:c3W-6,height:13),size:6.8,singleLine:true)
            ay += 16
        }
        var atkNotes:[String] = []
        if readyAttacks.count > maxAtkRows {
            atkNotes.append("+\(readyAttacks.count - maxAtkRows) more attacks")
        }
        if !hero.spells.isEmpty {
            atkNotes.append("Spell Save DC \(hero.spellDC) · Spell Attack \(signed(hero.spellAttack + hero.testPenalty))")
        }
        let summaryText = atkNotes.joined(separator:" · ")
        if !summaryText.isEmpty && ay + 12 < atkBox.maxY - 14 {
            drawFieldText(summaryText,fieldName:"AttacksSpellSummary",in:CGRect(x:atkInner.minX,y:ay+1,width:atkInner.width,height:12),size:7.0,weight:.medium,color:classicMuted,singleLine:true)
            ay += 15
        }
        if ay + 10 < atkBox.maxY - 16 {
            let noteRect = CGRect(x:atkInner.minX,y:ay,width:atkInner.width,height:atkBox.maxY-16-ay)
            drawFieldText("",fieldName:"AttacksSpellcasting",in:noteRect,size:7.2,color:classicInk)
        }
        drawBoxBottomTitle("Attacks & Spellcasting",in:atkBox)

        // Equipment & Coins
        let eqY = atkBox.maxY + 7
        let eqBox = CGRect(x:midX,y:eqY,width:midColW,height:endY-eqY)
        drawClassicFrame(eqBox,fill:.white,cut:5,lineWidth:0.95)
        let coinW:CGFloat = 46
        let coinKeys = ["cp","sp","ep","gp","pp"]
        let balances = hero.currencyBalances
        let coinH:CGFloat = 19
        let coinSpacing = min(22.0,max(16.0,(eqBox.height - 26)/5))
        for (idx,key) in coinKeys.enumerated() {
            let units = balances.first(where:{ $0.id == key })?.minorUnits ?? 0
            let formatted = units % 100 == 0 ? "\(units/100)" : CurrencyBalance.format(units)
            drawCoinBadge(CGRect(x:eqBox.minX+6,y:eqBox.minY+7+CGFloat(idx)*coinSpacing,width:coinW,height:coinH),code:key.uppercased(),amount:formatted)
        }
        let invX = eqBox.minX + coinW + 12
        let invW = eqBox.maxX - invX - 7
        let totalWeight = hero.items.reduce(0.0) { $0 + Double($1.quantity)*$1.weight }
        drawClassicText(String(format:"Total weight: %.1f lb",totalWeight),in:CGRect(x:invX,y:eqBox.minY+7,width:invW,height:10),size:6.6,weight:.bold,color:classicMuted,singleLine:true)
        let sortedItems = hero.items.sorted { $0.equipped != $1.equipped ? $0.equipped : $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let eqFieldTop = eqBox.minY + 19
        let eqFieldH = max(20.0,eqBox.maxY - 26 - eqFieldTop)
        let maxItems = max(0,Int(eqFieldH / 11.2))
        var itemLines = sortedItems.prefix(maxItems).map {
            ($0.equipped ? "● ":"○ ") + $0.name + ($0.quantity > 1 ? " ×\($0.quantity)":"") + ($0.attuned == true ? " [A]":"")
        }
        if sortedItems.count > maxItems {
            itemLines.append("+\(sortedItems.count - maxItems) more · equipment appendix")
        }
        drawFieldText(itemLines.joined(separator:"\n"),fieldName:"Equipment",in:CGRect(x:invX,y:eqFieldTop,width:invW,height:eqFieldH),size:7.0)
        drawBoxBottomTitle("Equipment",in:eqBox)

        // --- RIGHT COLUMN: Personality Traits / Ideals / Bonds / Flaws + Features & Traits ---
        let roleplayH = min(296.0,bodyH * 0.41)
        let roleplayTray = CGRect(x:rightX,y:contentTop,width:rightColW,height:roleplayH)
        let rTrayPath = NSBezierPath(roundedRect:roleplayTray,xRadius:7,yRadius:7)
        classicTray.setFill(); rTrayPath.fill()

        let rpPad:CGFloat = 6
        let rpGap:CGFloat = 4.5
        let rpBoxH = (roleplayH - 2*rpPad - 3*rpGap) / 4
        let rpFields:[(String,String,String?)] = [
            ("Personality Traits","PersonalityTraits",hero.personalityTraits),
            ("Ideals","Ideals",hero.ideals),
            ("Bonds","Bonds",hero.bonds),
            ("Flaws","Flaws",hero.flaws)
        ]
        for (idx,(title,fieldName,value)) in rpFields.enumerated() {
            let box = CGRect(x:rightX+rpPad,y:contentTop+rpPad+CGFloat(idx)*(rpBoxH+rpGap),width:rightColW-2*rpPad,height:rpBoxH)
            drawClassicFrame(box,fill:.white,cut:4,lineWidth:0.95)
            let trimmed = value?.trimmingCharacters(in:.whitespacesAndNewlines) ?? ""
            if trimmed.isEmpty {
                drawRuledLines(in:box,spacing:12,topOffset:2,bottomReserve:13)
            }
            drawFieldText(trimmed,fieldName:fieldName,in:CGRect(x:box.minX+7,y:box.minY+3,width:box.width-14,height:box.height-15),size:7.1)
            drawBoxBottomTitle(title,in:box)
        }

        // Features & Traits
        let featY = roleplayTray.maxY + 7
        let featBox = CGRect(x:rightX,y:featY,width:rightColW,height:endY-featY)
        drawClassicFrame(featBox,fill:.white,cut:5,lineWidth:0.95)
        let allFeatures = hero.pdfEssentialFeatures
        let counters = (hero.counters ?? []) + (hero.featureEntries ?? []).compactMap(\.counter)
        var fy = featBox.minY + 7
        let featLimitY = featBox.maxY - 26
        var shownFeatures = 0
        var featureLines:[String] = []
        for feat in allFeatures {
            guard fy + 11.5 <= featLimitY else { break }
            featureLines.append("• " + feat)
            fy += 11.8
            shownFeatures += 1
        }
        let overflowFeatures = Array(allFeatures.dropFirst(shownFeatures))
        if !counters.isEmpty && fy + 22 <= featLimitY {
            featureLines.append("")
            featureLines.append("RESOURCES")
            fy += 15
            for counter in counters {
                guard fy + 11.5 <= featLimitY else { break }
                featureLines.append("\(counter.name): \(counter.current)/\(counter.maximum) (\(counter.resetSummary))")
                fy += 11.2
            }
        }
        drawFieldText(featureLines.joined(separator:"\n"),fieldName:"FeaturesTraits",in:CGRect(x:featBox.minX+8,y:featBox.minY+7,width:featBox.width-16,height:max(20,featLimitY-(featBox.minY+7))),size:7.1)
        if !overflowFeatures.isEmpty {
            drawClassicText("+\(overflowFeatures.count) more on Page 2 · Additional Features",in:CGRect(x:featBox.minX+8,y:featBox.maxY-25,width:featBox.width-16,height:10),size:6.2,color:classicMuted,singleLine:true)
        }
        drawBoxBottomTitle("Features & Traits",in:featBox)
        y = endY
        return overflowFeatures
    }

    func classicPage2(_ hero:Hero,overflowFeatures:[String]) {
        let m:CGFloat = 24
        let fullW = size.width - 2*m
        let contentTop = drawBannerHeader(
            leftTitle:hero.name,
            leftCaption:"Character Name",
            leftFieldName:"CharacterName2",
            rightFields:[
                ("Age",hero.age ?? "","Age"),
                ("Height",hero.height ?? "","Height"),
                ("Weight",hero.weight ?? "","Weight"),
                ("Eyes",hero.eyes ?? "","Eyes"),
                ("Skin",hero.skin ?? "","Skin"),
                ("Hair",hero.hair ?? "","Hair")
            ],
            topY:22
        )
        let endY = size.height - 26
        let bodyH = endY - contentTop
        let colGap:CGFloat = 10
        let leftW = fullW * 0.34
        let rightW = fullW - leftW - colGap
        let rightX = m + leftW + colGap

        // Left: Character Appearance (Portrait) + Character Backstory
        let appH = min(270.0,bodyH * 0.39)
        let appBox = CGRect(x:m,y:contentTop,width:leftW,height:appH)
        drawClassicFrame(appBox,fill:.white,cut:5,lineWidth:0.95)
        let appNotes = hero.appearanceNotes?.trimmingCharacters(in:.whitespacesAndNewlines) ?? ""
        let portraitH = (appNotes.isEmpty && !fillable) ? (appH - 24) : (appH * 0.68)
        let portraitRect = CGRect(x:appBox.minX+8,y:appBox.minY+8,width:appBox.width-16,height:portraitH)
        if hero.portrait != nil {
            drawPortraitImage(hero.portrait,in:portraitRect)
        } else if appNotes.isEmpty {
            drawClassicText("No portrait set",in:portraitRect,size:8,align:.center,color:classicRule,singleLine:true)
        }
        if !appNotes.isEmpty || fillable {
            let noteTop = hero.portrait != nil ? portraitRect.maxY + 6 : (fillable ? portraitRect.maxY + 6 : appBox.minY + 8)
            drawFieldText(appNotes,fieldName:"AppearanceNotes",in:CGRect(x:appBox.minX+8,y:noteTop,width:appBox.width-16,height:max(16,appBox.maxY-16-noteTop)),size:7.5)
        }
        drawBoxBottomTitle("Character Appearance",in:appBox)

        let backY = appBox.maxY + 8
        let backBox = CGRect(x:m,y:backY,width:leftW,height:endY-backY)
        drawClassicFrame(backBox,fill:.white,cut:5,lineWidth:0.95)
        let backstory = hero.backstory?.trimmingCharacters(in:.whitespacesAndNewlines) ?? ""
        if backstory.isEmpty {
            drawRuledLines(in:backBox,spacing:14)
        }
        drawFieldText(backstory,fieldName:"Backstory",in:CGRect(x:backBox.minX+8,y:backBox.minY+8,width:backBox.width-16,height:backBox.height-24),size:7.6)
        drawBoxBottomTitle("Character Backstory",in:backBox)

        // Right: Allies & Organizations (with Symbol inset), Additional Features & Traits, Treasure
        let alliesH = min(225.0,bodyH * 0.32)
        let alliesBox = CGRect(x:rightX,y:contentTop,width:rightW,height:alliesH)
        drawClassicFrame(alliesBox,fill:.white,cut:5,lineWidth:0.95)
        let symbolW = min(132.0,rightW * 0.42)
        let symbolH = min(140.0,alliesH - 26)
        let symbolRect = CGRect(x:alliesBox.maxX - symbolW - 8,y:alliesBox.minY + 8,width:symbolW,height:symbolH)
        let symTray = NSBezierPath(roundedRect:symbolRect,xRadius:4,yRadius:4)
        classicTray.setFill(); symTray.fill()
        drawClassicText("NAME",in:CGRect(x:symbolRect.minX+6,y:symbolRect.minY+4,width:symbolRect.width-12,height:8),size:5.4,weight:.bold,color:classicMuted,singleLine:true)
        let nameBox = CGRect(x:symbolRect.minX+5,y:symbolRect.minY+13,width:symbolRect.width-10,height:14)
        NSColor.white.setFill(); NSBezierPath(roundedRect:nameBox,xRadius:2,yRadius:2).fill()
        drawFieldText(hero.factionName ?? "",fieldName:"FactionName",in:nameBox.insetBy(dx:4,dy:1),size:7.2,weight:.semibold,singleLine:true)
        let emblemBox = CGRect(x:symbolRect.minX+5,y:nameBox.maxY+4,width:symbolRect.width-10,height:symbolRect.height-44)
        drawClassicFrame(emblemBox,fill:.white,cut:3,lineWidth:0.85)
        if let emblemImg = hero.factionSymbol ?? hero.creatures?.first(where:{ $0.isActive && $0.image != nil })?.image {
            drawPortraitImage(emblemImg,in:emblemBox.insetBy(dx:4,dy:4))
        }
        drawClassicText("SYMBOL",in:CGRect(x:symbolRect.minX+6,y:symbolRect.maxY-11,width:symbolRect.width-12,height:9),size:5.6,weight:.bold,align:.center,color:classicMuted,singleLine:true)

        let alliesTextRect = CGRect(x:alliesBox.minX+8,y:alliesBox.minY+8,width:symbolRect.minX - alliesBox.minX - 14,height:alliesH - 24)
        let alliesText = hero.alliesAndOrganizations?.trimmingCharacters(in:.whitespacesAndNewlines) ?? ""
        if alliesText.isEmpty {
            drawRuledLines(in:alliesTextRect,spacing:14,topOffset:0,bottomReserve:2)
        }
        drawFieldText(alliesText,fieldName:"Allies",in:alliesTextRect,size:7.6)
        drawBoxBottomTitle("Allies & Organizations",in:alliesBox)

        let addFeatY = alliesBox.maxY + 8
        let addFeatH = (endY - addFeatY - 8) * 0.54
        let addFeatBox = CGRect(x:rightX,y:addFeatY,width:rightW,height:addFeatH)
        drawClassicFrame(addFeatBox,fill:.white,cut:5,lineWidth:0.95)
        var extraBlocks:[String] = []
        if !overflowFeatures.isEmpty {
            extraBlocks.append("Continued Features: " + overflowFeatures.joined(separator:" · "))
        }
        if !hero.conditions.isEmpty || (hero.exhaustionLevel ?? 0) > 0 {
            let cond = hero.conditions.isEmpty ? "None" : hero.conditions.joined(separator:", ")
            extraBlocks.append("Conditions: \(cond) · Exhaustion \(hero.exhaustionLevel ?? 0)")
        }
        if let creatures = hero.creatures, !creatures.isEmpty {
            extraBlocks.append("Companions & Summons: " + creatures.map { "\($0.name) (\($0.hp)/\($0.maximumHP) HP, AC \($0.ac))" }.joined(separator:" · "))
        }
        if let customAdd = hero.additionalFeatures?.trimmingCharacters(in:.whitespacesAndNewlines), !customAdd.isEmpty {
            extraBlocks.append(customAdd)
        }
        if extraBlocks.isEmpty {
            drawRuledLines(in:addFeatBox,spacing:14)
        }
        drawFieldText(extraBlocks.joined(separator:"\n\n"),fieldName:"AdditionalFeatures",in:CGRect(x:addFeatBox.minX+8,y:addFeatBox.minY+8,width:addFeatBox.width-16,height:addFeatBox.height-24),size:7.5)
        drawBoxBottomTitle("Additional Features & Traits",in:addFeatBox)

        let treasureY = addFeatBox.maxY + 8
        let treasureBox = CGRect(x:rightX,y:treasureY,width:rightW,height:endY-treasureY)
        drawClassicFrame(treasureBox,fill:.white,cut:5,lineWidth:0.95)
        var treasureParts:[String] = []
        if let tr = hero.treasure?.trimmingCharacters(in:.whitespacesAndNewlines), !tr.isEmpty {
            treasureParts.append(tr)
        }
        let extraCurrencies = (hero.currencies ?? []).filter { !["cp","sp","ep","gp","pp"].contains($0.id) && $0.minorUnits > 0 }
        if !extraCurrencies.isEmpty {
            treasureParts.append("Other Currencies: " + extraCurrencies.map { "\($0.name): \($0.formatted)" }.joined(separator:" · "))
        }
        if treasureParts.isEmpty {
            drawRuledLines(in:treasureBox,spacing:14)
        }
        drawFieldText(treasureParts.joined(separator:"\n\n"),fieldName:"Treasure",in:CGRect(x:treasureBox.minX+8,y:treasureBox.minY+8,width:treasureBox.width-16,height:treasureBox.height-24),size:7.6)
        drawBoxBottomTitle("Treasure",in:treasureBox)
        y = endY
    }

    func classicPage3(_ hero:Hero) {
        let m:CGFloat = 24
        let fullW = size.width - 2*m
        let topY:CGFloat = 22
        let headerH:CGFloat = 68
        let leftW = fullW * 0.36
        let rightW = fullW - leftW - 6
        let rx = m + leftW + 6

        drawClassicText("DRAKEBOUND",in:CGRect(x:m+6,y:topY,width:leftW-12,height:15),size:8,weight:.bold,serif:true,align:.center,color:classicInk,singleLine:true)
        let classRibbon = CGRect(x:m,y:topY+17,width:leftW,height:36)
        drawClassicFrame(classRibbon,fill:.white,cut:6,lineWidth:1.2,double:true)
        drawFieldText(hero.characterClass,fieldName:"SpellcastingClass",in:classRibbon.insetBy(dx:10,dy:4),size:12,weight:.bold,serif:true,align:.center,singleLine:true)
        drawClassicText("SPELLCASTING CLASS",in:CGRect(x:m+12,y:topY+55,width:leftW-24,height:10),size:6.2,weight:.bold,align:.center,color:classicMuted,singleLine:true)

        let statsTray = CGRect(x:rx,y:topY+4,width:rightW,height:headerH-2)
        drawClassicFrame(statsTray,fill:classicTray,cut:6,lineWidth:1.0)
        let statPad:CGFloat = 7
        let statW = (statsTray.width - 4*statPad)/3
        let statItems = [
            ("SPELLCASTING\nABILITY","SpellcastingAbility",abilities[hero.castingAbility]),
            ("SPELL SAVE DC","SpellSaveDC","\(hero.spellDC)"),
            ("SPELL ATTACK\nBONUS","SpellAttackBonus",signed(hero.spellAttack+hero.testPenalty))
        ]
        for (idx,(title,fieldName,val)) in statItems.enumerated() {
            let sx = statsTray.minX + statPad + CGFloat(idx)*(statW+statPad)
            let box = CGRect(x:sx,y:statsTray.minY+5,width:statW,height:statsTray.height-25)
            drawClassicFrame(box,fill:.white,cut:4,lineWidth:0.95)
            drawFieldText(val,fieldName:fieldName,in:box.insetBy(dx:4,dy:2),size:idx == 0 ? 9.5:12.5,weight:.bold,align:.center,singleLine:true)
            drawClassicText(title,in:CGRect(x:sx,y:box.maxY+2,width:statW,height:16),size:5.1,weight:.bold,align:.center,color:classicMuted)
        }

        let contentTop = topY + headerH + 12
        let endY = size.height - 26
        let bodyH = endY - contentTop
        let colGap:CGFloat = 10
        let colW = (fullW - 2*colGap) / 3

        let byLevel = Dictionary(grouping:hero.spells.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending },by:\.level)
        let colGroups:[[(level:Int,weight:CGFloat)]] = [
            [(0,0.28),(1,0.38),(2,0.34)],
            [(3,0.34),(4,0.34),(5,0.32)],
            [(6,0.26),(7,0.26),(8,0.24),(9,0.24)]
        ]

        var omittedSpells = 0
        for (colIdx,tiers) in colGroups.enumerated() {
            let cx = m + CGFloat(colIdx)*(colW + colGap)
            let tierGap:CGFloat = 10
            let gapTotal = CGFloat(tiers.count - 1) * tierGap
            let usableColH = bodyH - gapTotal
            var ty = contentTop
            for tier in tiers {
                let tierH = usableColH * tier.weight
                drawSpellTier(
                    in:CGRect(x:cx,y:ty,width:colW,height:tierH),
                    level:tier.level,
                    spells:byLevel[tier.level] ?? [],
                    slotsTotal:tier.level == 0 ? 0 : (hero.slots[tier.level-1] + (hero.hasPactMagic && hero.effectivePactSlotLevel == tier.level ? (hero.pactSlots ?? 0) : 0)),
                    slotsUsed:tier.level == 0 ? 0 : (hero.usedSlots[tier.level-1] + (hero.hasPactMagic && hero.effectivePactSlotLevel == tier.level ? (hero.pactSlotsUsed ?? 0) : 0)),
                    heroAbility:hero.castingAbility,
                    omitted:&omittedSpells
                )
                ty += tierH + tierGap
            }
        }
        if omittedSpells > 0 {
            drawClassicText("\(omittedSpells) additional spell(s): include the Spell Reference appendix for the complete spellbook.",in:CGRect(x:m,y:endY+1,width:fullW,height:11),size:6.6,weight:.medium,align:.center,color:classicMuted,singleLine:true)
        }
        y = endY
    }

    func drawSpellTier(in rect:CGRect,level:Int,spells:[Spell],slotsTotal:Int,slotsUsed:Int,heroAbility:Int,omitted:inout Int) {
        let headerH:CGFloat = 22
        let badgeW:CGFloat = 22
        let badgeRect = CGRect(x:rect.minX,y:rect.minY,width:badgeW,height:headerH)
        let pillRect = CGRect(x:rect.minX+badgeW-4,y:rect.minY+2,width:rect.width-badgeW+4,height:headerH-4)
        drawClassicFrame(pillRect,fill:.white,cut:4,lineWidth:0.95)
        // Level shield on left
        let shield = chamferPath(badgeRect,cut:4)
        NSColor.white.setFill(); shield.fill()
        classicLine.setStroke(); shield.lineWidth = 1.1; shield.stroke()
        drawClassicText("\(level)",in:badgeRect,size:10.5,weight:.bold,align:.center,singleLine:true)

        if level == 0 {
            drawClassicText("CANTRIPS",in:CGRect(x:pillRect.minX+8,y:pillRect.minY,width:pillRect.width-14,height:pillRect.height),size:7.2,weight:.bold,align:.center,singleLine:true)
        } else {
            let splitX = pillRect.minX + pillRect.width * 0.44
            let div = NSBezierPath(); div.lineWidth = 0.85; classicLine.setStroke()
            div.move(to:NSPoint(x:splitX,y:pillRect.minY)); div.line(to:NSPoint(x:splitX,y:pillRect.maxY)); div.stroke()
            drawFieldText(slotsTotal > 0 ? "\(slotsTotal)" : "",fieldName:"SlotsTotal\(level)",in:CGRect(x:pillRect.minX+4,y:pillRect.minY,width:splitX-pillRect.minX-6,height:pillRect.height),size:8.5,weight:.bold,align:.center,singleLine:true)
            drawFieldText(slotsTotal > 0 ? "\(slotsUsed)" : "",fieldName:"SlotsExpended\(level)",in:CGRect(x:splitX+2,y:pillRect.minY,width:pillRect.maxX-splitX-6,height:pillRect.height),size:8.5,weight:.medium,align:.center,singleLine:true)
            drawClassicText("SLOTS TOTAL",in:CGRect(x:pillRect.minX+4,y:rect.minY-8,width:splitX-pillRect.minX-4,height:7),size:4.8,weight:.bold,align:.center,color:classicMuted,singleLine:true)
            drawClassicText("SLOTS EXPENDED",in:CGRect(x:splitX+2,y:rect.minY-8,width:pillRect.maxX-splitX-4,height:7),size:4.8,weight:.bold,align:.center,color:classicMuted,singleLine:true)
        }

        let listTop = rect.minY + headerH + 4
        let listBottom = rect.maxY - 2
        let rowH:CGFloat = 12.2
        let rowCount = max(1,Int((listBottom - listTop) / rowH))
        let hasOverflow = spells.count > rowCount
        let printableCount = hasOverflow ? max(0,rowCount - 1) : spells.count
        if hasOverflow { omitted += spells.count - printableCount }

        for i in 0..<rowCount {
            let ry = listTop + CGFloat(i)*rowH
            let lineY = ry + rowH - 1.5
            let line = NSBezierPath(); line.lineWidth = 0.45; classicRule.setStroke()
            line.move(to:NSPoint(x:rect.minX + (level == 0 ? 2:12),y:lineY))
            line.line(to:NSPoint(x:rect.maxX-2,y:lineY))
            line.stroke()

            let isOverflowRow = hasOverflow && i == rowCount - 1
            if level > 0 && !isOverflowRow {
                let rank = i < printableCount ? (spells[i].prepared ? 1:0) : 0
                drawFieldCheck(fieldName:"SpellPrepared_L\(level)_\(i+1)",center:NSPoint(x:rect.minX+6,y:ry+rowH/2-0.5),radius:2.6,rank:rank)
            }
            if i < printableCount {
                let spell = spells[i]
                let textX = rect.minX + (level == 0 ? 4:14)
                let tags = [
                    spell.requiresConcentration ? "C":nil,
                    spell.ritual == true ? "R":nil,
                    spell.castingAbility.flatMap { $0 == heroAbility ? nil:String(abilities[$0].prefix(3)).uppercased() }
                ].compactMap { $0 }.joined(separator:" ")
                let tagW:CGFloat = (tags.isEmpty || fillable) ? 0 : 26
                let displayValue = (fillable && !tags.isEmpty) ? "\(spell.name) [\(tags)]" : spell.name
                drawFieldText(displayValue,fieldName:"SpellName_L\(level)_\(i+1)",in:CGRect(x:textX,y:ry,width:rect.maxX-textX-tagW-2,height:rowH-1),size:7.1,weight:spell.prepared ? .medium:.regular,singleLine:true)
                if !fillable && !tags.isEmpty {
                    drawClassicText(tags,in:CGRect(x:rect.maxX-tagW-2,y:ry,width:tagW,height:rowH-1),size:5.8,weight:.bold,align:.right,color:classicMuted,singleLine:true)
                }
            } else if isOverflowRow {
                drawClassicText("+\(spells.count - printableCount) more in Spell Reference",in:CGRect(x:rect.minX+14,y:ry,width:rect.width-16,height:rowH-1),size:6.2,color:classicMuted,singleLine:true)
            } else if fillable {
                let textX = rect.minX + (level == 0 ? 4:14)
                drawFieldText("",fieldName:"SpellName_L\(level)_\(i+1)",in:CGRect(x:textX,y:ry,width:rect.maxX-textX-2,height:rowH-1),size:7.1,singleLine:true)
            }
        }
    }
}

// MARK: - Compact 2-Page Sheet Rendering

extension PDFSheetWriter {
    var ink:NSColor { NSColor(calibratedWhite:0.14,alpha:1) }
    func rule(_ rect:CGRect) {
        NSColor(calibratedWhite:0.77,alpha:1).setStroke()
        let path = NSBezierPath(roundedRect:rect,xRadius:4,yRadius:4); path.lineWidth=0.6; path.stroke()
    }
    func label(_ title:String,_ rect:CGRect) {
        NSColor(calibratedWhite:0.94,alpha:1).setFill(); NSBezierPath(rect:rect).fill()
        draw(title.uppercased(),in:rect.insetBy(dx:5,dy:4),size:8,bold:true,color:ink)
    }
    func clipped(_ text:String,_ rect:CGRect,size:CGFloat = 9,bold:Bool = false) {
        NSGraphicsContext.saveGraphicsState(); NSBezierPath(rect:rect).addClip()
        let p=NSMutableParagraphStyle(); p.lineBreakMode = .byTruncatingTail
        (text as NSString).draw(in:rect,withAttributes:[.font:bold ? NSFont.boldSystemFont(ofSize:size):NSFont.systemFont(ofSize:size),.foregroundColor:ink,.paragraphStyle:p])
        NSGraphicsContext.restoreGraphicsState()
    }
    func compactCharacter(_ hero:Hero) {
        let m:CGFloat=28, gap:CGFloat=9, full=size.width-56, end=size.height-40
        clipped(hero.name,CGRect(x:m,y:47,width:full,height:29),size:22,bold:true)
        clipped("\(hero.characterClass)  ·  Level \(hero.level)  ·  \(hero.edition)",CGRect(x:m,y:78,width:full,height:15),size:10)
        clipped("\(hero.ancestry)  ·  \(hero.background)  ·  \(hero.alignment)",CGRect(x:m,y:96,width:full,height:14),size:9)
        let cell=(full-5*gap)/6
        for i in 0..<6 {
            let x=m+CGFloat(i)*(cell+gap)
            rule(CGRect(x:x,y:118,width:cell,height:60))
            clipped(String(abilities[i].prefix(3)).uppercased(),CGRect(x:x+7,y:124,width:cell-14,height:11),size:8,bold:true)
            clipped("\(hero.effectiveScore(i))",CGRect(x:x+7,y:136,width:cell-14,height:24),size:19,bold:true)
            clipped("Modifier "+signed(hero.modifier(i)),CGRect(x:x+7,y:162,width:cell-14,height:11),size:7)
        }
        let top:CGFloat=190, usable=full-2*gap, left=usable*0.25, mid=usable*0.35, right=usable-left-mid
        let mx=m+left+gap, rx=mx+mid+gap
        var ly=top
        label("Saving throws",CGRect(x:m,y:ly,width:left,height:18)); ly+=22
        for i in 0..<6 {
            let mark=hero.isSaveProficient(i) ? "●":"○"
            clipped(mark+" "+String(abilities[i].prefix(3)),CGRect(x:m+4,y:ly,width:left-42,height:13),size:8.2)
            clipped(signed(hero.saveBonus(i)+hero.testPenalty),CGRect(x:m+left-32,y:ly,width:30,height:13),size:8.2,bold:true); ly+=15
        }
        ly+=6; label("Skills",CGRect(x:m,y:ly,width:left,height:18)); ly+=22
        for skill in skills {
            let rank=hero.effectiveSkillRank(skill.0)
            let mark = rank >= 2 ? "◉ " : rank == 1 ? "● " : "○ "
            clipped(mark+skill.0,CGRect(x:m+3,y:ly,width:left-35,height:13),size:7.6)
            clipped(signed(hero.skillBonus(skill.0,skill.1)+hero.testPenalty),CGRect(x:m+left-30,y:ly,width:29,height:13),size:8.2,bold:true); ly+=14.5
        }
        clipped("● Trained   ◉ Expertise   ○ Untrained",CGRect(x:m,y:ly+6,width:left,height:12),size:6.8)
        label("Proficiency  "+signed(hero.proficiency),CGRect(x:m,y:ly+24,width:left,height:20))
        label("Passive perception  \(hero.passivePerception)",CGRect(x:m,y:ly+49,width:left,height:20))
        var cy=top
        let cw=(mid-10)/3
        for (i,stat) in [("AC",String(hero.armorClass)),("INIT",signed(hero.initiative+hero.testPenalty)),("SPEED","\(hero.movement) ft")].enumerated() {
            let x=mx+CGFloat(i)*(cw+5); rule(CGRect(x:x,y:cy,width:cw,height:44))
            clipped(stat.0,CGRect(x:x+5,y:cy+5,width:cw-10,height:11),size:7,bold:true)
            clipped(stat.1,CGRect(x:x+5,y:cy+20,width:cw-10,height:20),size:13,bold:true)
        }
        cy+=52; label("Hit points",CGRect(x:mx,y:cy,width:mid,height:18)); cy+=23
        clipped("\(hero.hp) / \(hero.maximumHP)",CGRect(x:mx+5,y:cy,width:mid*0.60,height:25),size:20,bold:true)
        clipped("Temp  \(hero.tempHP)",CGRect(x:mx+mid*0.62,y:cy+5,width:mid*0.38,height:16),size:8.5)
        cy+=30
        clipped("Hit dice  "+hero.pdfHitDice,CGRect(x:mx+4,y:cy,width:mid-8,height:13),size:7.8);cy+=16
        clipped("Death saves  \(hero.deathSuccesses) ✓ / \(hero.deathFailures) ✕",CGRect(x:mx+4,y:cy,width:mid-8,height:13),size:7.8);cy+=16
        clipped("Inspiration  "+(hero.inspiration ? "●":"○"),CGRect(x:mx+4,y:cy,width:mid-8,height:13),size:7.8);cy+=21
        label("Attacks",CGRect(x:mx,y:cy,width:mid,height:18));cy+=23
        let attacks=hero.readyAttacks
        if attacks.isEmpty { clipped("No ready attacks",CGRect(x:mx+4,y:cy,width:mid-8,height:13),size:7.8);cy+=17 }
        for attack in attacks.prefix(5) {
            clipped(attack.name,CGRect(x:mx+4,y:cy,width:mid-8,height:14),size:8.4,bold:true);cy+=13.5
            clipped(signed(hero.attackBonus(attack)+hero.testPenalty)+" to hit  ·  "+hero.expression(attack.damage,bonus:hero.damageBonus(attack),targets:hero.attackTargets(attack,damage:true))+" "+attack.type,CGRect(x:mx+4,y:cy,width:mid-8,height:13),size:7.6);cy+=20
        }
        if attacks.count > 5 { clipped("+\(attacks.count-5) other attacks",CGRect(x:mx+4,y:cy,width:mid-8,height:12),size:7);cy+=15 }
        cy+=3;label("Resources",CGRect(x:mx,y:cy,width:mid,height:18));cy+=23
        let counters=(hero.counters ?? [])+(hero.featureEntries ?? []).compactMap(\.counter)
        let counterCapacity=min(7,max(0,Int((end-80-cy)/29)))
        for counter in counters.prefix(counterCapacity) {
            clipped(counter.name,CGRect(x:mx+4,y:cy,width:mid-47,height:13),size:7.8,bold:true)
            clipped("\(counter.current)/\(counter.maximum)",CGRect(x:mx+mid-40,y:cy,width:37,height:13),size:8.4,bold:true);cy+=13
            clipped(counter.resetSummary,CGRect(x:mx+4,y:cy,width:mid-8,height:11),size:6.8);cy+=16
        }
        if counters.count > counterCapacity { clipped("+\(counters.count-counterCapacity) other resources",CGRect(x:mx+4,y:cy,width:mid-8,height:12),size:7);cy+=14 }
        cy+=4;label("Conditions",CGRect(x:mx,y:min(cy,end-54),width:mid,height:18))
        clipped((hero.conditions.isEmpty ? "None":hero.conditions.joined(separator:", "))+" · Exhaustion \(hero.exhaustionLevel ?? 0)",CGRect(x:mx+4,y:min(cy,end-54)+23,width:mid-8,height:13),size:7.8)
        var ry=top
        label("Features & traits",CGRect(x:rx,y:ry,width:right,height:18));ry+=22
        let features=hero.pdfEssentialFeatures
        let maxFeatures=20
        for name in features.prefix(maxFeatures) { clipped(name,CGRect(x:rx+4,y:ry,width:right-8,height:12),size:7.6);ry+=11.5 }
        if features.count > maxFeatures { clipped("+\(features.count-maxFeatures) more · reference appendix",CGRect(x:rx+4,y:ry,width:right-8,height:11),size:6.8);ry+=13 }
        ry+=8;label("Equipment",CGRect(x:rx,y:ry,width:right,height:18));ry+=22
        clipped("\(hero.gold) gp  ·  "+String(format:"%.1f lb",hero.items.reduce(0) { $0+Double($1.quantity)*$1.weight }),CGRect(x:rx+4,y:ry,width:right-8,height:12),size:7.8,bold:true);ry+=17
        let inventory=hero.items.sorted { $0.equipped != $1.equipped ? $0.equipped:$0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let capacity=max(0,Int((end-ry-20)/11.5))
        for item in inventory.prefix(capacity) {
            clipped((item.equipped ? "● ":"○ ")+item.name+(item.quantity > 1 ? " ×\(item.quantity)":"")+(item.attuned == true ? " [A]":""),CGRect(x:rx+4,y:ry,width:right-8,height:12),size:7.6);ry+=11.5
        }
        if inventory.count > capacity { clipped("+\(inventory.count-capacity) more · equipment appendix",CGRect(x:rx+4,y:ry,width:right-8,height:11),size:6.8);ry+=13 }
        clipped("● Equipped   [A] Attuned",CGRect(x:rx+4,y:min(ry+5,end-12),width:right-8,height:12),size:6.8)
        y=end
    }
    func compactSpells(_ hero:Hero) {
        let m:CGFloat=28, full=size.width-56, gap:CGFloat=14, cw=(full-gap)/2, end=size.height-43
        clipped(hero.name+" · Spellbook",CGRect(x:m,y:47,width:full,height:25),size:20,bold:true)
        let stats="\(abilities[hero.castingAbility])  |  Save DC \(hero.spellDC)  |  Attack \(signed(hero.spellAttack+hero.testPenalty))"
        clipped(stats,CGRect(x:m,y:80,width:full,height:16),size:10,bold:true)
        var slotParts=hero.slots.indices.filter { hero.slots[$0] > 0 }.map { "L\($0+1)  \(max(0,hero.slots[$0]-hero.usedSlots[$0]))/\(hero.slots[$0])" }
        if hero.hasPactMagic { slotParts.append("Pact Lv\(hero.effectivePactSlotLevel)  \(hero.pactSlotsRemaining)/\(hero.pactSlots ?? 0)") }
        var slotText=slotParts.joined(separator:"     ")
        if slotText.isEmpty { slotText="No spell slots" }
        label("Slots remaining / total",CGRect(x:m,y:106,width:full,height:20))
        clipped(slotText,CGRect(x:m+5,y:132,width:full-10,height:16),size:10)
        clipped("● Prepared   ○ Unprepared   C Concentration   R Ritual   A Action   B Bonus   Rx Reaction",CGRect(x:m,y:157,width:full,height:13),size:7)
        if let spell=hero.concentratingSpell { clipped("Concentrating: "+spell.name,CGRect(x:m,y:173,width:full,height:13),size:8,bold:true) }
        let start:CGFloat=195
        let spells=hero.spells.sorted { $0.level == $1.level ? $0.name.localizedStandardCompare($1.name) == .orderedAscending:$0.level < $1.level }
        let levelCount=Set(spells.map(\.level)).count
        let totalHeight=CGFloat(spells.count)*23+CGFloat(levelCount)*21
        let target=min(end-start,max(100,ceil(totalHeight/2)))
        var column=0,sy=start,lastLevel = -1,shown=0
        for spell in spells {
            let heading=spell.level != lastLevel
            let needed:CGFloat=23+(heading ? 21:0)
            if column == 0 && sy+needed > start+target && shown > 0 { column=1;sy=start;lastLevel = -1 }
            guard sy+23+(spell.level != lastLevel ? 21:0) <= end-18 else { break }
            let x=m+CGFloat(column)*(cw+gap)
            if spell.level != lastLevel {
                label(spell.level == 0 ? "Cantrips":"Level \(spell.level)",CGRect(x:x,y:sy,width:cw,height:17));sy+=21;lastLevel=spell.level
            }
            clipped(spell.prepared ? "●":"○",CGRect(x:x+3,y:sy,width:12,height:11),size:7.5)
            clipped(spell.name,CGRect(x:x+16,y:sy,width:cw-19,height:12),size:8.2,bold:true);sy+=12
            let time=spell.time.lowercased().contains("reaction") ? "Rx":spell.time.lowercased().contains("bonus") ? "B":spell.time.lowercased().contains("action") ? "A":spell.time
            let flags=[spell.requiresConcentration ? "C":nil,spell.ritual == true ? "R":nil,spell.castingAbility.flatMap { $0 == hero.castingAbility ? nil:String(abilities[$0].prefix(3)).uppercased() }].compactMap { $0 }.joined(separator:" · ")
            clipped(time+" · "+spell.range+(flags.isEmpty ? "":" · "+flags),CGRect(x:x+16,y:sy,width:cw-19,height:11),size:7.0);sy+=11;shown+=1
        }
        if shown < spells.count { clipped("\(spells.count-shown) additional spells: include the spell reference appendix for the complete list.",CGRect(x:m,y:end-10,width:full,height:13),size:8) }
        if spells.isEmpty { clipped("No spells recorded",CGRect(x:m,y:start,width:full,height:20),size:10) }
        y=end
    }
}
