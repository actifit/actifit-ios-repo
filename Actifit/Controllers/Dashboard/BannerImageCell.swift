//
//  BannerImageCell.swift
//  Actifit
//
//  Created by Ali Jaber on 21/07/2023.
//

import UIKit
import Combine
class BannerImageCell: UICollectionViewCell {
    @IBOutlet weak var containerView: UIView!
    @IBOutlet weak var bannerImageView: UIImageView!
    // One shade and one title per cell. Cells are reused, so making these on every image load
    // stacked a new shade each time (darker and darker) and left cached images with none.
    private let shade = GradientView(frame: .zero)
    private let titleLabel = UILabel()
    private var cancellable: AnyCancellable?
    private static let imageCache = NSCache<NSString, UIImage>()
    var onGradientTap: ((String?)->())?
    var bannerObject: BannerImageModel? {
        didSet {
            setUI()
        }
    }
    override func awakeFromNib() {
        super.awakeFromNib()
        let gesture = UITapGestureRecognizer(target: self, action: #selector(openLink))
        bannerImageView.addGestureRecognizer(gesture)
        bannerImageView.isUserInteractionEnabled = true

        shade.frame = bannerImageView.bounds
        shade.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        shade.isHidden = true
        bannerImageView.addSubview(shade)

        titleLabel.textColor = .white
        titleLabel.numberOfLines = 0
        containerView.addSubview(titleLabel)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        titleLabel.frame = CGRect(x: 16, y: 16, width: max(0, containerView.bounds.width - 32), height: 100)
    }

    private func setUI() {
        cancellable?.cancel()
        titleLabel.attributedText = nil
        shade.isHidden = true
        bannerImageView.image = nil
        guard let banner = bannerObject else { return }
        getImage(url: banner.featuredImageUrl ?? "")
    }

    private func getImage(url: String) {
        if let cachedImage = BannerImageCell.imageCache.object(forKey: url as NSString) {
            bannerImageView.image = cachedImage
            showTitle()
            return
        }
        guard let imgURL = URL(string: url) else { return }
        cancellable = URLSession.shared.dataTaskPublisher(for: imgURL)
            .map { data, _ -> UIImage? in UIImage(data: data) }
            .receive(on: DispatchQueue.main)
            .replaceError(with: nil)
            .sink { [weak self] image in
                guard let self = self, self.bannerObject?.featuredImageUrl == url else { return }
                self.bannerImageView.image = image
                self.showTitle()
                guard let image = image else { return }
                BannerImageCell.imageCache.setObject(image, forKey: url as NSString)
            }
    }

    @objc func openLink() {
        onGradientTap?(bannerObject?.linkUrl)
    }

    private func showTitle() {
        shade.isHidden = false
        titleLabel.attributedText = NSAttributedString(string: bannerObject?.newsTitle ?? "", attributes: [
            .font: UIFont.systemFont(ofSize: 26).italicBold
        ])
    }
}
