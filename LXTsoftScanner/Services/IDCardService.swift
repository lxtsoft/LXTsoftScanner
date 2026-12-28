import UIKit

enum IDCardService {
    static func compose(front: UIImage, back: UIImage) -> UIImage {
        let pageSize = CGSize(width: 1240, height: 1754)
        return UIGraphicsImageRenderer(size: pageSize).image { context in
            UIColor.white.setFill()
            UIRectFill(CGRect(origin: .zero, size: pageSize))

            let titleAttributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 42, weight: .semibold),
                .foregroundColor: UIColor.darkGray
            ]
            ("证件复印" as NSString).draw(at: CGPoint(x: 72, y: 70), withAttributes: titleAttributes)

            let width: CGFloat = 1040
            let cardHeight: CGFloat = 656
            let frontRect = CGRect(x: 100, y: 210, width: width, height: cardHeight)
            let backRect = CGRect(x: 100, y: 930, width: width, height: cardHeight)
            drawAspectFit(front, in: frontRect)
            drawAspectFit(back, in: backRect)

            let footerAttributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 24, weight: .regular),
                .foregroundColor: UIColor.lightGray
            ]
            ("仅限本地生成" as NSString).draw(at: CGPoint(x: 72, y: 1665), withAttributes: footerAttributes)
        }
    }

    private static func drawAspectFit(_ image: UIImage, in rect: CGRect) {
        let scale = min(rect.width / image.size.width, rect.height / image.size.height)
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        image.draw(
            in: CGRect(
                x: rect.midX - size.width / 2,
                y: rect.midY - size.height / 2,
                width: size.width,
                height: size.height
            )
        )
    }
}
