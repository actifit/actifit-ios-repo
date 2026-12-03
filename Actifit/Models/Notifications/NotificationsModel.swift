//
//  NotificationsModel.swift
//  Actifit
//
//  Created by Ali Jaber on 27/07/2023.
//

import Foundation
struct NotificationModel: Codable {
    /// The account the notification is for (the reader).
    let user: String?
    /// The account that acted (commented, sent a request...): `action_taker`, read with
    /// convertFromSnakeCase like every reply (BaseNetworkService).
    let actionTaker: String?
    let details: String?
    let date: String?
    let url: String?
    /// e.g. "friendship_request"; optional so older payloads still decode.
    let type: String?
}
