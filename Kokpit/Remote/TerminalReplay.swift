import Foundation
import SwiftTerm

/// Terminalin o anki ekranı, başka bir terminale beslenecek biçimde. Telefon bağlanana kadar çıktı yakalanmaz;
/// bağlanınca telefonun ekranı bununla kurulur, sonrası canlı çıktıyla sürer.
enum TerminalReplay {
    /// Geçmişten alınan en çok satır.
    static let historyRows = 2000

    static func seed(of view: TerminalView) -> Data {
        guard let snapshot = view.terminalContentSnapshot(region: .history(maximumScrollbackRows: historyRows)) else { return Data() }
        return seed(from: snapshot)
    }

    static func seed(from snapshot: TerminalContentSnapshot) -> Data {
        let state = snapshot.inputState
        var text = ""
        if snapshot.bufferKind == .alt { text += "\u{1B}[?1049h" }
        text += "\u{1B}[H\u{1B}[2J"
        // Renkler alınmaz: telefon kendi temasıyla çizer.
        text += TerminalContentSnapshot(inputState: state, bufferKind: snapshot.bufferKind, dimensions: snapshot.dimensions,
                                        capturedRange: snapshot.capturedRange, liveTopRow: snapshot.liveTopRow, rows: snapshot.rows,
                                        cursorRow: snapshot.cursorRow, cursorColumn: snapshot.cursorColumn).ansiRepresentation()
        let row = min(max(snapshot.cursorRow - snapshot.liveTopRow, 0), max(snapshot.dimensions.rows - 1, 0))
        text += "\u{1B}[\(row + 1);\(snapshot.cursorColumn + 1)H"
        if state.applicationCursor { text += "\u{1B}[?1h" }
        if state.bracketedPasteMode { text += "\u{1B}[?2004h" }
        if state.focusReportingEnabled { text += "\u{1B}[?1004h" }
        let mouse: Int? = switch state.mouseMode {
        case .off: nil
        case .x10: 9
        case .vt200: 1000
        case .buttonEventTracking: 1002
        case .anyEvent: 1003
        }
        if let mouse { text += "\u{1B}[?\(mouse)h\u{1B}[?1006h" }
        return Data(text.utf8)
    }
}
