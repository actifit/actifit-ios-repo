//
//  NotificationViewModel.swift
//  Actifit
//
//  Created by Ali Jaber on 25/07/2023.
//

import Foundation
import Combine
import UIKit
class NotificationViewModel {
  var httpClient  = HTTPClient()
  var cancellables = Set<AnyCancellable>()
  var notificationsList: [NotificationModel] = []
  private let notificationDataReceivedSubject =  PassthroughSubject<Bool, Never>()
  // Holds the latest loader state, so the screen gets it even when it subscribes after loading
  // has already started or ended (loading begins in init, before viewDidLoad binds).
  private let loaderStatus = CurrentValueSubject<Bool, Never>(true)
  var loaderStatusPublisher: AnyPublisher<Bool, Never> {
    // removeDuplicates: the replayed true and the load's own send(true) must not show the loader
    // twice, because every SwiftLoader show adds a window tap recognizer and one hide removes only one.
    return loaderStatus.removeDuplicates().receive(on: DispatchQueue.main).eraseToAnyPublisher()
  }
  var notificationsPublisher: AnyPublisher<Bool, Never> {
    return notificationDataReceivedSubject.receive(on: DispatchQueue.main).eraseToAnyPublisher()
  }

  init () {
    Task {
      await getNotifications()
    }
  }

 func getNotifications() async {
    loaderStatus.send(true)
    // Guests have no notifications: hide the loader instead of leaving it up forever.
    guard let username  = User.current()?.steemit_username else {
      loaderStatus.send(false)
      return
    }
    let notifications = await httpClient.getNotifications(username: username)
    self.loaderStatus.send(false)
    switch notifications {
    case .success(let notifications):
        self.notificationsList = Array(notifications.reversed())
        self.notificationDataReceivedSubject.send(true)
    case .failure(let failure):
        print("Error, please try again")
    }
  }
}
