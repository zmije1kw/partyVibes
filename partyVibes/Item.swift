//
//  Item.swift
//  partyVibes
//
//  Created by Kevin Zmijewski on 8/30/25.
//

import Foundation
import SwiftData

@Model
final class Item {
    var timestamp: Date
    
    init(timestamp: Date) {
        self.timestamp = timestamp
    }
}
