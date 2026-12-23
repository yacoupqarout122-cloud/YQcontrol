// Added for YQcontrol (2026).

import GameBrains
import StardiveProtocol

extension GameGrid {
    /// The same grid on the lines of a picture of the screen, which is `width` points wide.
    func onLines(of picture: BoardImage, width: Double) -> GameGrid {
        let scale = width / Double(picture.width)
        guard scale > 0, columns > 0, rows > 0 else { return self }
        let frame = GridVision.onLines(BoardFrame(
            x: area.left / scale, y: area.top / scale, cellWidth: (area.right - area.left) / scale / Double(columns),
            cellHeight: (area.bottom - area.top) / scale / Double(rows), columns: columns, rows: rows), in: picture)
        func tenth(_ value: Double) -> Double { (value * scale * 10).rounded() / 10 }
        return GameGrid(area: ScreenArea(left: tenth(frame.x), top: tenth(frame.y), right: tenth(frame.x + frame.cellWidth * Double(columns)),
                                         bottom: tenth(frame.y + frame.cellHeight * Double(rows))), columns: columns, rows: rows)
    }
}
