//
//  PostToSeemitViewModel.swift
//  Actifit
//
//  Created by Ali Jaber on 15/07/2024.
//

import Foundation
import UIKit
import SwiftUI
import HealthKit
import Combine
enum PostState {
    case none
    case success
    case failure
}

class PostToSeemitViewModel2: ObservableObject {
    var activityTypes = ["Aerobics", "BasketBall","Badminton", "Boxing", "Bootcamp","Calisthenics", "Chasing Pokemons", "Cricket", "Crossfit", "Cycling", "Daily Activity", "Dancing", "Elliptical", "Fitness Gaming", "Football", "Gardening", "Geocaching", "Golf", "Gym", "Hiking", "Hockey", "Home Improvement", "House Chores", "Jogging", "Kayaking", "Kettlebell Training", "Kid Play", "Martial Arts", "Moving Around Office", "Photowalking","Pickle Ball", "Plogging" ,"Rollerblading", "Rope Skipping", "Running", "Sailing", "Scootering", "Shopping", "Shoveling", "Skating", "Skiing", "Snowshoeing", "Stair Climbing", "Stair Mill", "Street Workout", "Stretching", "Swimming", "Table Tennis", "Tennis", "Treadmill", "Volleyball", "Walking", "Weight Lifting", "Yard Work", "Yoga"].sorted()
    /// The common activities shown up-front as chips; the rest sit behind "Show more" (Android parity).
    let topActivities = ["Walking", "Running", "Cycling", "Gym", "Dancing", "Yoga", "Swimming", "Hiking", "Daily Activity", "Weight Lifting"]
    var randomHints = ["Describe your day's activity using original content in as little as a few sentences. The more the merrier!","What did you do today?", "Got some cool content to share?", "The more original content you write, the better the potential rewards!", "Did you cross some milestones today? tell the world about it!", "How's your fitness journey going? share it with other actifitters", "You got cool pics from your walk/jog/workout/...? Let's go"]
    var activityDate = ""
    var activityDateToSave = Date()
    var detailedActivityStepsDataString = ""
    var healthStore = HKHealthStore()
    var postPayout = ""
    @Published var postTitle: String = ""
    @Published var reportTags: String = ""
    @Published var isToday: Bool = true
    @Published var isHealthStore: Bool = false
    @Published var stepCount: String = "0"
    @Published var showActivityTypes = false
    @Published var selectedActivities: [String] = ["Activity Type"]
    @Published var height: String = ""
    @Published var weight: String = ""
    @Published var bodyFat: String = ""
    @Published var waist: String = ""
    @Published var thights: String = ""
    @Published var chest: String = ""
    @Published var markDownCharacterCount: Int = 0
    @Published var markDownContent: String = ""
    /// Debounced mirror of `markDownContent` used to drive the (expensive) Markdown
    /// preview. Rendering the live value on every keystroke re-parsed the whole
    /// document each character and made the editor flicker; this updates ~300ms
    /// after the user pauses instead.
    @Published var previewContent: String = ""
    private var cancellables = Set<AnyCancellable>()
    @Published var showLoader = false
    @Published var showMarkDownInfoAlert = false
    var activityPostModel: PostActivityModel? = nil
    @Published var showCharityAlert: Bool = false
    @Published var showMinStepsAlert: Bool = false
    @Published var showMinCharsAlert: Bool = false
    @Published var showNoActivitiesAlert: Bool = false
    @Published var showNotReachedMinimumAlert: Bool = false
    @Published var showSuccessPosting: Bool = false
    @Published var showVideoNotice = false
    private(set) var videoNotice = ""
    /// Shared: going back and opening the screen again mid-post must not send a second report.
    private static var isPosting = false
    private static let posted = Notification.Name("ReportPosted")
    @Published var postState: PostState = .none
    var selectedActivitiesString: String {
        selectedActivities.joined(separator: ", ")
    }

    init() {
        self.activityDate = AppDelegate.todayStartDate().dateString()
        self.btnTodayTapped()

        // Drive the preview off a debounced copy of the editor text and persist
        // the draft here (instead of re-writing `markDownContent` on every
        // keystroke), so typing no longer re-parses Markdown each character.
        $markDownContent
            .debounce(for: .milliseconds(300), scheduler: RunLoop.main)
            .removeDuplicates()
            .sink { [weak self] value in
                self?.previewContent = value
                UserDefaults.standard.postContent = value
            }
            .store(in: &cancellables)

        // The draft is gone once it is posted, on every open report screen.
        NotificationCenter.default.publisher(for: PostToSeemitViewModel2.posted)
            .sink { [weak self] _ in self?.getInitialMarkdownContent() }
            .store(in: &cancellables)

        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: {
            AgeGate.whenCleared { [weak self] in self?.getHealthKitPermission() }//Todo: remove this
        })
    }
    var stepCountInDigit: Int {
        return Int(stepCount) ?? 0
    }

    func updatePostContent(content: String) {
        UserDefaults.standard.postContent = content
        markDownContent = content
    }

    lazy var settings = {
        return Settings.current()
    }()

    var sanitizedMarkDownContent: String {
        markDownContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : markDownContent
    }

    func getInitialMarkdownContent() {
        markDownContent =  UserDefaults.standard.postContent ?? ""
        // The draft is shared by the accounts on this phone; a video isn't.
        if let video = ThreeSpeakVideo.saved, video.owner != arenaCurrentUser() { detach(video) }
        previewContent = markDownContent
    }

    func todayDateStringWithFormat(format : String) -> String {
        let dateFormatter = DateFormatter.init()
        dateFormatter.dateFormat = format
        dateFormatter.timeZone = NSTimeZone.local
        return dateFormatter.string(from: Date())
    }

    func uploadImage(image: UIImage) async {
        DispatchQueue.main.async {
            self.showLoader = true
        }

        let deviceUUID: String = await (UIDevice.current.identifierForVendor?.uuidString)!
//        _ = deviceUUID + String(Date().ticks)

        do {
            let imageURL = try await ImageUploadManager().uploadImage(image)

            DispatchQueue.main.async {
                self.showLoader = false

                if let data = UserDefaults.standard.postContent {
                    let newContent = data + "\n" + (imageURL + " " + "\n")
                    UserDefaults.standard.postContent = newContent
                    self.markDownContent = newContent
                } else {
                    self.markDownContent = imageURL
                    UserDefaults.standard.postContent = imageURL
                }
            }
        } catch {
            print(error.localizedDescription)
            DispatchQueue.main.async {
                self.showLoader = false
            }
            print(error.localizedDescription)
        }
    }

    var isActivityTypeEmpty: Bool {
        return selectedActivities.contains("Activity Type")
    }

    var isContentValid: Bool {
        return (postContent?.count ?? 0) < 100
    }

    var isReportTagsEmpty: Bool {
        return reportTags.isEmpty
    }

    var isStepsValid: Bool {
        return stepCountInDigit > 500
    }

    var username: String {
        return User.current()?.steemit_username ?? ""
    }

    func btnTodayTapped() {
        isToday = true
        stepCount = "\(0)"

        // Get today's start date
        let todayStartDate = AppDelegate.todayStartDate()
        self.activityDate = todayStartDate.dateString()   // undo a previous Yesterday tap
        self.activityDateToSave = todayStartDate

        // Filter and find the activity for today
        if let activity = Activity.allWithoutCountZero().first(where: { resetTime(date: $0.date) == resetTime(date: todayStartDate) }) {
            stepCount = "\(activity.steps)"
            isHealthStore = false
            self.makeTodayAllEnteriesAsDetailedActivityString()
            // The phone's own count only stands in until Health answers, when Health is the source.
            if ActivityTrackingViewModel.storedTrackingMode == .health { self.getHealthKitPermission() }
        } else {
            self.getHealthKitPermission()
        }
    }

    func makeTodayAllEnteriesAsDetailedActivityString() {
        self.detailedActivityStepsDataString = ""
        let todayDateString = Date().getTodaysDateYearAndMonthAndDay()
        let dataList = ActivityFifteenMinutesInterval.all().filter({$0.steps != 0 && $0.date == todayDateString})

        self.detailedActivityStepsDataString = dataList.map { activity in
            let timeSlot = activity.interval.replacingOccurrences(of: ":", with: "")
            let stepsInTimeSlot = String(activity.steps)
            return timeSlot + stepsInTimeSlot
        }.joined(separator: "|")
    }

    func btnYesterdayTapped() {
        isToday = false
        // the post must carry yesterday's date; the 15-minute breakdown is only kept for today
        let yesterday = AppDelegate.todayStartDate().yesterday
        activityDate = yesterday.dateString()
        activityDateToSave = yesterday
        detailedActivityStepsDataString = ""
        stepCount = "0"   // never yesterday's date with today's steps while Health answers
        retrieveStepCount { steps in
            DispatchQueue.main.async {
                guard !self.isToday else { return }   // Today was tapped meanwhile
                self.isHealthStore = true
                self.stepCount = "\(steps ?? 0)"
            }
        }
    }

    func resetTime(date: Date) -> Date{
        let currentDate = date.setTime(hour: 00, min: 00, sec: 00)!

        return currentDate
    }

    /// The selected day's recorded steps from Apple Health.
    func retrieveStepCount(completion: @escaping (_ stepRetrieved: Int?) -> Void) {
        let day = isToday ? Date() : AppDelegate.todayStartDate().yesterday
        HealthKitManager.shared.retrieveStepCount(day: day, completion: completion)
    }

    func getHealthKitPermission() {
        //TODO: use healthkit Manager
        guard HKHealthStore.isHealthDataAvailable() else {
            print("Health kit is unavailable")
            return
        }
        let stepsCount = HKObjectType.quantityType(forIdentifier: HKQuantityTypeIdentifier.stepCount)!
        self.healthStore.requestAuthorization(toShare: [], read: [stepsCount]) { (success, error) in
            if success {
                let wasToday = self.isToday
                self.retrieveStepCount { (steps) in
                    DispatchQueue.main.async{
                        guard self.isToday == wasToday else { return }   // the other day was tapped meanwhile
                        // Nothing readable (empty, or access refused): keep the phone's own count.
                        guard let steps = steps else { return }
                        self.isHealthStore = true
                        self.stepCount = String(steps)
                    }
                }
            }
            else {
                if error != nil {
                    print(error ?? "")
                }
                print("Permission denied.")
            }
        }
    }

    /// The report's video, while its link is still in the text (the user may have deleted it).
    var attachedVideo: ThreeSpeakVideo? {
        guard let video = ThreeSpeakVideo.saved, video.owner == arenaCurrentUser(), video.isIn(markDownContent) else { return nil }
        return video
    }

    /// Puts the video at the top of the report, in place of an earlier one.
    func attach(_ video: ThreeSpeakVideo) {
        let text = ThreeSpeakVideo.saved?.removed(from: markDownContent) ?? markDownContent
        ThreeSpeakVideo.saved = video
        markDownContent = video.addedToTop(of: text)
        UserDefaults.standard.postContent = markDownContent
    }

    private func detach(_ video: ThreeSpeakVideo) {
        ThreeSpeakVideo.saved = nil
        updatePostContent(content: video.removed(from: markDownContent))
    }

    /// What the user wrote: the video's lines don't count toward the minimum length.
    var writtenContent: String {
        return attachedVideo?.removed(from: markDownContent) ?? markDownContent
    }

    func postToSteemitBtnAction() {
        var charityDisplayName = ""
        var charityName = ""

        var activityJson = [String : Any]()

        if let settings = self.settings {
            if settings.is100SPSelected {
                postPayout = "full_SP_Pay"
            } else if settings.isLiquidHBDSelected {
                postPayout = "liquid_Pay"
            } else if settings.isDeclinePayoutSelected {
                postPayout = "decline_Pay"
            } else if settings.isSbdSPPaySystemSelected {
                postPayout = "50_50_SBD_SP_Pay"
            } else {
                postPayout = "full_SP_Pay"
            }
            //send charity_name if is donating to charity and charity name is not empty
            if settings.isDonatingCharity {
                charityDisplayName = settings.charityDisplayName
                charityName = settings.charityName
            }
            if !(charityName.isEmpty) {
                activityJson[PostKeys.charity] = charityName
            }
            //updating from saved settings
        }


        self.proceeedPostingWith(json: activityJson)
    }

    func triggerCharityAlert() {
        if let settings = settings {
            if settings.isDonatingCharity && !(settings.charityName.isEmpty) {
                showCharityAlert = true
            } else {
                postToSteemitBtnAction()
            }

        } else {
            postToSteemitBtnAction()
        }
    }


    func proceeedPostingWith(json : [String : Any]) {
        guard !PostToSeemitViewModel2.isPosting else { return }
        // Hard 500-step minimum removed by request; the 5,000 "post anyway?"
        // confirmation on the submit button is the only step-count gate now.
        if selectedActivities.isEmpty || selectedActivities.contains("Activity Type") {
            showNoActivitiesAlert = true
            return
        }

        var activityJson = json
        if isHealthStore {
            activityJson[PostKeys.dataTrackingSource] = "healthapp"
        }
        else if Activity.allWithoutCountZero().first(where: {resetTime(date: $0.date) == resetTime(date: AppDelegate.todayStartDate())}) != nil{//else if let activity =
            activityJson[PostKeys.dataTrackingSource] = "Device Tracking"
        }

        let contentText = writtenContent.trimmingCharacters(in: .whitespacesAndNewlines)
        if contentText.count < PostContentMinCharsCount {
            showMinCharsAlert = true
            return
        }

        let userName = User.current()?.steemit_username.byTrimming(string: "@").lowercased()
        let privatePostingKey = User.postingKey
        activityJson[PostKeys.author] = userName
        activityJson[PostKeys.posting_key] = privatePostingKey
        activityJson[PostKeys.title] =  postTitle
        activityJson[PostKeys.content] = markDownContent
        activityJson[PostKeys.tags] = reportTags
        activityJson[PostKeys.step_count] = Int(stepCount)
        activityJson[PostKeys.activity_type] = selectedActivitiesString
        activityJson[PostKeys.height] = height
        activityJson[PostKeys.weight] = weight
        activityJson[PostKeys.chest] =  chest
        activityJson[PostKeys.waist] =  waist
        activityJson[PostKeys.thighs] =  thights
        activityJson[PostKeys.bodyfat] = bodyFat
        activityJson[PostKeys.activityDate] = self.activityDate.replacingOccurrences(of: "-", with: "")
        activityJson[PostKeys.detailedActivity] = self.detailedActivityStepsDataString
        activityJson[PostKeys.fitbitUserId] = ""   // Fitbit login is retired; the field stays for the API

        activityJson[PostKeys.reportSTEEMPayMode] = postPayout
        if let actifitUserId = UserDefaults.standard.string(forKey: "actifitUserID") {
            activityJson[PostKeys.actifitUserID] = actifitUserId
        } else {
            activityJson[PostKeys.actifitUserID] = ""
        }
        var measurementSystem = MeasurementSystem.metric.rawValue
        if let settings = self.settings {
            measurementSystem = settings.measurementSystem
        }
        activityJson[PostKeys.weightUnit] = measurementSystem == MeasurementSystem.metric.rawValue ? MeasurementUnit.metric.kg : MeasurementUnit.us.lb
        activityJson[PostKeys.heightUnit] = measurementSystem == MeasurementSystem.metric.rawValue ? MeasurementUnit.metric.cm : MeasurementUnit.us.inch
        activityJson[PostKeys.chestUnit] = measurementSystem == MeasurementSystem.metric.rawValue ? MeasurementUnit.metric.cm : MeasurementUnit.us.inch
        activityJson[PostKeys.waistUnit] = measurementSystem == MeasurementSystem.metric.rawValue ? MeasurementUnit.metric.cm : MeasurementUnit.us.inch
        activityJson[PostKeys.thighsUnit] = measurementSystem == MeasurementSystem.metric.rawValue ? MeasurementUnit.metric.cm : MeasurementUnit.us.inch
        activityJson[PostKeys.timeZone] = NSCalendar.current.timeZone.abbreviation()
        activityJson[PostKeys.appType] = AppType
        activityJson[PostKeys.appVersion] = UIApplication.appVersion
        // The post server's app check, as on Android. A build with the template values
        // (CI) leaves it out rather than send the placeholders; release5.sh refuses to
        // archive with them.
        let checkKey = Secrets.reportCheckKey, checkValue = Secrets.reportCheckValue
        if !checkKey.isEmpty && !checkValue.isEmpty && !checkKey.hasPrefix("YOUR_") && !checkValue.hasPrefix("YOUR_") {
            activityJson[checkKey] = checkValue
        }
        let finalJsonObject = activityJson
        let video = attachedVideo
        let day = activityDate
        PostToSeemitViewModel2.isPosting = true
        showLoader = true
        Task { @MainActor in
            var json = finalJsonObject
            defer { PostToSeemitViewModel2.isPosting = false }
            // A report whose reply got lost may be on Hive: then it is done, not sent again.
            if let sent = ThreeSpeakVideo.sent, sent.owner == arenaCurrentUser(), sent.sentFor == day {
                let posted = await ThreeSpeakUploader.isPosted(sent)
                if posted == true { return self.reportPosted(PostActivityModel(status: "success", permlink: sent.permlink), day: day) }
                if posted == nil { return self.stop(VideoText.cannotCheckLast) }
            }
            // The post takes the video's permlink, so a video already in an earlier report would
            // overwrite that report. Only a clear "no such post" lets it in; otherwise nothing is
            // posted, since a report can't be taken back to add its video.
            if let video = video {
                let posted = await ThreeSpeakUploader.isPosted(video)
                guard posted == false else {
                    if posted == true { self.detach(video) }
                    return self.stop(posted == true ? VideoText.alreadyPosted : VideoText.cannotCheck)
                }
                ThreeSpeakVideo.sent = video
                ThreeSpeakVideo.sent?.sentFor = day
                json.merge(video.postFields(title: self.postTitle)) { current, _ in current }
            }
            await self.postActvityWith(json: json, day: day)
        }
    }

    /// Nothing was posted; `notice` says why.
    private func stop(_ notice: String) {
        showLoader = false
        videoNotice = notice
        showVideoNotice = true
    }

    @MainActor
    func postActvityWith(json : [String : Any], day: String) async {
        showLoader = true
        let postActivity = await HTTPClient().postActivity(body: json)
        showLoader = false
        switch postActivity {
        case .success(let activityModel) where activityModel.status == "success":
            reportPosted(activityModel, day: day)
        default:
            self.postState = .failure
        }
    }

    private func reportPosted(_ model: PostActivityModel, day: String) {
        showLoader = false
        activityPostModel = model
        ThreeSpeakVideo.saved = nil
        // Another day's or account's report stays remembered.
        if let sent = ThreeSpeakVideo.sent, sent.owner == arenaCurrentUser(), sent.sentFor == day { ThreeSpeakVideo.sent = nil }
        postState = .success
        UserDefaults.standard.postContent = ""
        NotificationCenter.default.post(name: PostToSeemitViewModel2.posted, object: nil)
        UserDefaults.standard.set(true, forKey: DhfVotePrompt.justPostedKey)
        if let currentUser = User.current() {
            currentUser.updateUser(steemit_username: currentUser.steemit_username, private_posting_key: "", last_post_date: activityDateToSave)
        }
    }

    var postContent: String? {
        return UserDefaults.standard.postContent
    }

}

extension Data {
    mutating func append(_ string: String) {
        if let data = string.data(using: .utf8) {
            append(data)
        }
    }
}

