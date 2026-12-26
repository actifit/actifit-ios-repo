import Foundation
import Photos
import UIKit


class ActifitAlbum: NSObject {
    static let albumName = "Actifit"
    static let sharedInstance = ActifitAlbum()
    
    var assetCollection: PHAssetCollection!
    // photos taken before the album exists (the first save on a new install): saved once it is made
    private var pendingImages: [UIImage] = []
    // an album is being made right now (photos wait for it)
    private var creating = false
    
    override init() {
        super.init()
        
        if let assetCollection = fetchAssetCollectionForAlbum() {
            self.assetCollection = assetCollection
            return
        }
        
        if PHPhotoLibrary.authorizationStatus() != PHAuthorizationStatus.authorized {
            PHPhotoLibrary.requestAuthorization({ (status: PHAuthorizationStatus) -> Void in
                ()
            })
        }
        
        if PHPhotoLibrary.authorizationStatus() == PHAuthorizationStatus.authorized {
            self.createAlbum()
        } else {
            PHPhotoLibrary.requestAuthorization(requestAuthorizationHandler)
        }
    }
    
    func requestAuthorizationHandler(status: PHAuthorizationStatus) {
        if PHPhotoLibrary.authorizationStatus() == PHAuthorizationStatus.authorized {
            // ideally this ensures the creation of the photo album even if authorization wasn't prompted till after init was done
            // the album may already exist (a reinstall): it could not be looked up before access
            if let existing = fetchAssetCollectionForAlbum() {
                DispatchQueue.main.async {
                    self.assetCollection = existing
                    let waiting = self.pendingImages
                    self.pendingImages = []
                    waiting.forEach { self.save(image: $0) }
                }
                return
            }
            print("trying again to create the album")
            self.createAlbum()
        } else {
            DispatchQueue.main.async { self.pendingImages = [] }   // no access: nothing will be saved
            print("should really prompt the user to let them know it's failed")
        }
    }
    
    func createAlbum() {
        DispatchQueue.main.async {
            if self.creating || self.assetCollection != nil { return }
            self.creating = true
            var albumId: String?
            PHPhotoLibrary.shared().performChanges({
                let request = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: ActifitAlbum.albumName)   // create an asset collection with the album name
                albumId = request.placeholderForCreatedAssetCollection.localIdentifier
            }) { success, error in
                DispatchQueue.main.async {
                    self.creating = false
                    if success, let id = albumId {
                        self.assetCollection = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [id], options: nil).firstObject
                    } else {
                        print("error \(String(describing: error))")
                    }
                    // saved into the album, or dropped when it could not be made (never kept waiting)
                    let waiting = self.pendingImages
                    self.pendingImages = []
                    if self.assetCollection != nil { waiting.forEach { self.save(image: $0) } }
                }
            }
        }
    }
    
    func fetchAssetCollectionForAlbum() -> PHAssetCollection? {
        let fetchOptions = PHFetchOptions()
        fetchOptions.predicate = NSPredicate(format: "title = %@", ActifitAlbum.albumName)
        let collection = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: fetchOptions)
        
        if let _: AnyObject = collection.firstObject {
            return collection.firstObject
        }
        return nil
    }
    
    func save(image: UIImage) {
        if assetCollection == nil {
            // the album is still being made (it starts when photo access is granted): save it then,
            // unless access is refused, when nothing can be saved
            let status = PHPhotoLibrary.authorizationStatus()
            if status == .denied || status == .restricted { return }
            pendingImages.append(image)
            // access is there but no album (an earlier attempt failed): make it now; photos taken
            // before access was decided wait for the access answer instead
            if status == .authorized {
                if let existing = fetchAssetCollectionForAlbum() {
                    assetCollection = existing
                    let waiting = pendingImages
                    pendingImages = []
                    waiting.forEach { save(image: $0) }
                } else {
                    createAlbum()
                }
            }
            return
        }
        
        PHPhotoLibrary.shared().performChanges({
            let assetChangeRequest = PHAssetChangeRequest.creationRequestForAsset(from: image)
            let assetPlaceHolder = assetChangeRequest.placeholderForCreatedAsset
            let albumChangeRequest = PHAssetCollectionChangeRequest(for: self.assetCollection)
            let enumeration: NSArray = [assetPlaceHolder!]
            albumChangeRequest!.addAssets(enumeration)
            
        }, completionHandler: nil)
    }
}
