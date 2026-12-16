import Foundation

/// Everything the apps need from the backend. `RemoteWallpaperService` talks to
/// the real API; `MockWallpaperService` serves offline demo data.
public protocol WallpaperService: AnyObject, Sendable {
    /// `true` for the offline demo service.
    var isMock: Bool { get }
    /// Whether tokens are stored (the user may still need `me()` to confirm).
    var isAuthenticated: Bool { get }
    var authEvents: AuthEvents { get }
    /// The server origin, `nil` in demo mode.
    var serverURL: URL? { get }

    // MARK: Auth
    func registerEmail(email: String, password: String, displayName: String) async throws -> AuthResponse
    func loginEmail(email: String, password: String) async throws -> AuthResponse
    func sendPhoneCode(phone: String) async throws -> SendCodeResponse
    func verifyPhone(phone: String, code: String) async throws -> AuthResponse
    func loginApple(identityToken: String, displayName: String?) async throws -> AuthResponse
    /// Revokes the refresh token (best effort) and clears local tokens.
    func logout() async

    // MARK: Me
    func me() async throws -> Me
    func updateMe(_ patch: MePatch) async throws -> Me
    func deleteAccount() async throws
    func myWallpapers(status: WallpaperStatus?, cursor: String?) async throws -> Page<Wallpaper>
    func myCollection(_ collection: MyCollection, cursor: String?) async throws -> Page<Wallpaper>
    func myPurchases(cursor: String?) async throws -> Page<Purchase>

    // MARK: Discovery
    func feed(_ query: FeedQuery, cursor: String?, limit: Int) async throws -> Page<Wallpaper>
    func search(text: String, kind: WallpaperKind?, cursor: String?, limit: Int) async throws -> Page<Wallpaper>
    func searchUsers(text: String, cursor: String?) async throws -> Page<UserProfile>
    func categories() async throws -> [WallpaperCategory]
    func popularTags(limit: Int) async throws -> [PopularTag]

    // MARK: Wallpapers
    func wallpaper(id: String) async throws -> Wallpaper
    func related(id: String, cursor: String?) async throws -> Page<Wallpaper>
    func download(id: String, platform: DownloadPlatform) async throws -> DownloadResponse
    func setLiked(_ liked: Bool, wallpaperId: String) async throws -> LikeResponse
    func setFavorited(_ favorited: Bool, wallpaperId: String) async throws -> FavoriteResponse
    func comments(wallpaperId: String, cursor: String?) async throws -> Page<Comment>
    func postComment(wallpaperId: String, body: String, parentId: String?) async throws -> Comment
    func deleteComment(id: String) async throws
    func report(_ target: ReportTarget, id: String, reason: String) async throws

    // MARK: Publishing
    func createUpload(_ request: UploadRequest) async throws -> UploadTicket
    func upload(fileAt fileURL: URL, using ticket: UploadTicket, progress: @escaping @Sendable (Double) -> Void) async throws
    func createWallpaper(_ request: CreateWallpaperRequest) async throws -> Wallpaper
    func deleteWallpaper(id: String) async throws

    // MARK: Social
    func user(id: String) async throws -> UserProfile
    func userWallpapers(id: String, cursor: String?) async throws -> Page<Wallpaper>
    func follows(_ relation: FollowRelation, userId: String, cursor: String?) async throws -> Page<UserProfile>
    func setFollowing(_ following: Bool, userId: String) async throws -> FollowResponse

    // MARK: Store
    func storeProducts() async throws -> StoreProducts
    func submitApplePurchase(signedTransaction: String, wallpaperId: String?) async throws -> PurchaseResult
    func submitMockPurchase(productId: String, wallpaperId: String?) async throws -> PurchaseResult

    // MARK: Creator
    func earnings(cursor: String?) async throws -> Earnings

    // MARK: Health
    func healthCheck() async throws
}
