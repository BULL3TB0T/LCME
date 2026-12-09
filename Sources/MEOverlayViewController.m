#import "MEOverlayViewController.h"
#import "MEResultCell.h"
#import "MemScanner.h"
#import "FreezeManager.h"
#import "MEDefs.h"

static NSString *const kCellReuseID = @"MEResultCell";

static NSString *MEEnglishChangeConditionName(MEChangeCondition condition) {
    switch (condition) {
        case MEChangeConditionIncreased: return @"Increased";
        case MEChangeConditionDecreased: return @"Decreased";
        case MEChangeConditionChanged: return @"Changed";
        case MEChangeConditionUnchanged: return @"Unchanged";
        case MEChangeConditionIncreasedBy: return @"Increased By";
        case MEChangeConditionDecreasedBy: return @"Decreased By";
    }
    return @"Unknown";
}

typedef NS_ENUM(NSInteger, MESearchMode) {
    MESearchModeExact = 0,   // 完全一致
    MESearchModeRange,       // 範囲検索(min〜max)
    MESearchModeUnknown,     // 不明値検索(増加/減少/変化/不変/増減量指定)
};

// オーバーレイは対象アプリの既存ウィンドウに子ViewControllerとして相乗りする
// (独立したUIWindowは作らない)ため、パネル外へのタップは自前でシブリングの
// ビューへ受け流す必要がある。ヒット対象が自分自身(=空きスペース)だった場合に
// nilを返すことで、UIKitが同じ親を持つ下層のビュー(対象アプリ本体)へ
// タッチを回すようにする。
@interface MEPassthroughView : UIView
@end

@implementation MEPassthroughView

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hitView = [super hitTest:point withEvent:event];
    return hitView == self ? nil : hitView;
}

@end

@interface MEOverlayViewController () <UITableViewDataSource, UITableViewDelegate, MEResultCellDelegate, UITextFieldDelegate>

@property (nonatomic, strong) UIButton *toggleButton;
@property (nonatomic, strong) UIView *panelView;
@property (nonatomic, strong) UIView *headerView;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UIButton *closeButton;
@property (nonatomic, strong) UIButton *typeButton;
@property (nonatomic, strong) UISwitch *fullScanSwitch;
@property (nonatomic, strong) UILabel *fullScanLabel;
@property (nonatomic, strong) UISegmentedControl *modeControl;
@property (nonatomic, strong) UITextField *valueField;
@property (nonatomic, strong) UITextField *maxValueField;
@property (nonatomic, strong) UIButton *conditionButton;
@property (nonatomic, strong) UIButton *searchButton;
@property (nonatomic, strong) UIButton *narrowButton;
@property (nonatomic, strong) UITextField *addressField;
@property (nonatomic, strong) UIButton *addAddressButton;
@property (nonatomic, strong) UIButton *freezeMasterButton;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, strong) UIActivityIndicatorView *spinner;

@property (nonatomic, assign) MEValueType currentType;
@property (nonatomic, assign) MEChangeCondition currentChangeCondition;
@property (nonatomic, strong) NSArray<MEMatch *> *matches;
@property (nonatomic, assign) BOOL panelExpanded;
@property (nonatomic, assign) BOOL isBusy;
@property (nonatomic, weak) NSTimer *livePollTimer;

@end

@implementation MEOverlayViewController

- (void)loadView {
    // viewDidLoad内のレイアウト計算がself.view.boundsを直接使うため、
    // (呼び出し側で後からframeを上書きするにせよ)ここで画面サイズの
    // frameを持たせておく。デフォルトのUIViewController.loadView実装は
    // これと同等の挙動をするが、MEPassthroughViewを使うために明示している。
    self.view = [[MEPassthroughView alloc] initWithFrame:[UIScreen mainScreen].bounds];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor clearColor];
    self.currentType = MEValueTypeInt32;
    self.matches = @[];

    [self buildToggleButton];
    [self buildPanel];
    self.panelView.hidden = YES;

}

#pragma mark - Window and orientation changes

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    if (!self.toggleButton || !self.panelView) return;
    CGRect available = UIEdgeInsetsInsetRect(self.view.bounds, self.view.safeAreaInsets);
    if (CGRectIsEmpty(available)) return;
    CGFloat scale = MIN(1.0, MIN(CGRectGetWidth(available) / CGRectGetWidth(self.panelView.bounds),
                                 CGRectGetHeight(available) / CGRectGetHeight(self.panelView.bounds)));
    self.panelView.transform = CGAffineTransformMakeScale(scale, scale);
    [self clampViewToScreen:self.toggleButton];
    [self clampViewToScreen:self.panelView];
}

#pragma mark - トグルボタン(常時表示・ドラッグ可能)

- (void)buildToggleButton {
    // GameGuardian風の緑バッジ(濃緑の地に明るい緑のリング+グロー)。
    CGFloat size = 60;
    CGRect screen = self.view.bounds;
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    button.frame = CGRectMake(screen.size.width - size - 12, screen.size.height * 0.3, size, size);
    button.backgroundColor = [UIColor colorWithRed:0.04 green:0.16 blue:0.08 alpha:0.92];
    button.layer.cornerRadius = size / 2;
    button.layer.borderWidth = 2;
    button.layer.borderColor = [UIColor colorWithRed:0.3 green:0.95 blue:0.4 alpha:0.9].CGColor;
    button.layer.shadowColor = [UIColor colorWithRed:0.3 green:0.95 blue:0.4 alpha:1].CGColor;
    button.layer.shadowOpacity = 0.6;
    button.layer.shadowRadius = 6;
    button.layer.shadowOffset = CGSizeZero;
    [button setTitle:@"LCME" forState:UIControlStateNormal];
    [button setTitleColor:[UIColor colorWithRed:0.55 green:1 blue:0.6 alpha:1] forState:UIControlStateNormal];
    button.titleLabel.font = [UIFont boldSystemFontOfSize:12];
    button.titleLabel.adjustsFontSizeToFitWidth = YES;
    button.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleBottomMargin;

    // ドラッグはPanGestureRecognizerで処理する。純粋なタップ(移動なし)は
    // PanGestureRecognizerでは最小移動量を超えないとBegan/Endedへ遷移せず
    // コールバックが一切呼ばれないため、タップの検知はUIButton標準の
    // touchUpInsideに任せる(ボタンの見た目のハイライトもこれと連動する)。
    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handleTogglePan:)];
    [button addGestureRecognizer:pan];
    [button addTarget:self action:@selector(toggleExpanded) forControlEvents:UIControlEventTouchUpInside];

    [self.view addSubview:button];
    self.toggleButton = button;
}

- (void)handleTogglePan:(UIPanGestureRecognizer *)pan {
    UIView *view = pan.view;
    CGPoint translation = [pan translationInView:self.view];

    if (pan.state == UIGestureRecognizerStateChanged) {
        CGPoint center = view.center;
        center.x += translation.x;
        center.y += translation.y;
        view.center = center;
        [pan setTranslation:CGPointZero inView:self.view];
    } else if (pan.state == UIGestureRecognizerStateEnded) {
        [self clampViewToScreen:view];
    }
}

- (void)clampViewToScreen:(UIView *)view {
    CGRect available = UIEdgeInsetsInsetRect(self.view.bounds, self.view.safeAreaInsets);
    if (CGRectIsEmpty(available)) return;
    CGRect frame = view.frame;
    CGFloat halfWidth = CGRectGetWidth(frame) / 2.0;
    CGFloat halfHeight = CGRectGetHeight(frame) / 2.0;
    CGFloat minX = CGRectGetMinX(available) + halfWidth;
    CGFloat maxX = CGRectGetMaxX(available) - halfWidth;
    CGFloat minY = CGRectGetMinY(available) + halfHeight;
    CGFloat maxY = CGRectGetMaxY(available) - halfHeight;
    // Use center rather than frame when the panel has a scale transform.
    CGPoint center = view.center;
    center.x = minX > maxX ? CGRectGetMidX(available) : MAX(minX, MIN(center.x, maxX));
    center.y = minY > maxY ? CGRectGetMidY(available) : MAX(minY, MIN(center.y, maxY));
    if (!CGPointEqualToPoint(view.center, center)) view.center = center;
}

- (void)toggleExpanded {
    self.panelExpanded = !self.panelExpanded;
    self.panelView.hidden = !self.panelExpanded;
    self.toggleButton.hidden = self.panelExpanded;
    if (self.panelExpanded) {
        [self clampViewToScreen:self.panelView];
        [self reloadResultsPreservingSelection];
        [self startLivePolling];
    } else {
        // パネルを隠してもfirstResponderが残っているとキーボードが閉じないため明示的に解除する。
        [self.panelView endEditing:YES];
        [self stopLivePolling];
    }
}

#pragma mark - 値の変動追跡(表示中の候補一覧を定期的に読み直す)

- (void)startLivePolling {
    [self stopLivePolling];
    self.livePollTimer = [NSTimer scheduledTimerWithTimeInterval:0.5
                                                            target:self
                                                          selector:@selector(livePollTick)
                                                          userInfo:nil
                                                           repeats:YES];
}

- (void)stopLivePolling {
    [self.livePollTimer invalidate];
    self.livePollTimer = nil;
}

- (void)livePollTick {
    if (self.isBusy || self.matches.count == 0) return;

    // reloadDataはセルの再利用(dequeue)を伴い、編集中のセルであっても
    // firstResponder状態が壊れてキーボードが閉じてしまう。表示中のセルを
    // 直接書き換えることでセルの再利用を発生させず、編集中の入力を妨げない。
    for (MEResultCell *cell in self.tableView.visibleCells) {
        NSIndexPath *indexPath = [self.tableView indexPathForCell:cell];
        if (!indexPath || (NSUInteger)indexPath.row >= self.matches.count) continue;
        MEMatch *match = self.matches[indexPath.row];
        NSString *currentValue = [[MemScanner sharedScanner] readValueStringAtAddress:match.address type:match.type] ?: @"?";
        BOOL frozen = [FreezeManager.sharedManager entryForAddress:match.address] != nil;
        [cell configureWithMatch:match currentValueString:currentValue frozen:frozen];
    }
}

#pragma mark - パネル本体

- (void)buildPanel {
    CGFloat width = 300;
    CGFloat height = 520;
    CGRect screen = self.view.bounds;
    UIView *panel = [[UIView alloc] initWithFrame:CGRectMake(screen.size.width - width - 12, 80, width, height)];
    panel.backgroundColor = [UIColor colorWithRed:0.08 green:0.08 blue:0.08 alpha:0.92];
    panel.layer.cornerRadius = 14;
    panel.layer.masksToBounds = YES;
    panel.layer.borderWidth = 1;
    panel.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.15].CGColor;
    panel.autoresizingMask = UIViewAutoresizingNone;
    [self.view addSubview:panel];
    self.panelView = panel;

    CGFloat pad = 10;
    CGFloat y = 0;

    // ヘッダー(ドラッグハンドル)
    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, width, 36)];
    header.backgroundColor = [UIColor colorWithWhite:1 alpha:0.06];
    [panel addSubview:header];
    self.headerView = header;
    UIPanGestureRecognizer *headerPan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handlePanelPan:)];
    [header addGestureRecognizer:headerPan];

    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(pad, 0, width - 50, 36)];
    title.text = @"LCME";
    title.textColor = [UIColor colorWithRed:0.55 green:1 blue:0.6 alpha:1];
    title.font = [UIFont boldSystemFontOfSize:16];
    [header addSubview:title];
    self.titleLabel = title;

    UIButton *close = [UIButton buttonWithType:UIButtonTypeSystem];
    close.frame = CGRectMake(width - 40, 0, 36, 36);
    [close setTitle:@"—" forState:UIControlStateNormal];
    close.tintColor = [UIColor whiteColor];
    [close addTarget:self action:@selector(toggleExpanded) forControlEvents:UIControlEventTouchUpInside];
    [header addSubview:close];
    self.closeButton = close;

    y = 44;

    // 型選択 + 全領域スキャン
    UIButton *typeButton = [UIButton buttonWithType:UIButtonTypeSystem];
    typeButton.frame = CGRectMake(pad, y, 100, 30);
    [self styleSecondaryButton:typeButton];
    [typeButton addTarget:self action:@selector(typeButtonTapped) forControlEvents:UIControlEventTouchUpInside];
    [panel addSubview:typeButton];
    self.typeButton = typeButton;
    [self updateTypeButtonTitle];

    UISwitch *fullScanSwitch = [[UISwitch alloc] init];
    fullScanSwitch.frame = CGRectMake(width - pad - 51, y, 51, 30);
    fullScanSwitch.onTintColor = [UIColor systemOrangeColor];
    [panel addSubview:fullScanSwitch];
    self.fullScanSwitch = fullScanSwitch;

    UILabel *fullScanLabel = [[UILabel alloc] initWithFrame:CGRectMake(width - pad - 51 - 74, y + 6, 70, 18)];
    fullScanLabel.text = @"Full Scan";
    fullScanLabel.font = [UIFont systemFontOfSize:11];
    fullScanLabel.textColor = [UIColor lightGrayColor];
    fullScanLabel.textAlignment = NSTextAlignmentRight;
    [panel addSubview:fullScanLabel];
    self.fullScanLabel = fullScanLabel;

    y += 34;

    // 検索モード切り替え(完全一致/範囲/不明値)。範囲・不明値はString非対応。
    UISegmentedControl *modeControl = [[UISegmentedControl alloc] initWithItems:@[@"Exact", @"Range", @"Unknown"]];
    modeControl.frame = CGRectMake(pad, y, width - pad * 2, 30);
    modeControl.selectedSegmentIndex = MESearchModeExact;
    [modeControl addTarget:self action:@selector(modeControlChanged) forControlEvents:UIControlEventValueChanged];
    if (@available(iOS 13.0, *)) {
        modeControl.selectedSegmentTintColor = [UIColor colorWithRed:0.2 green:0.5 blue:0.9 alpha:0.9];
    }
    [panel addSubview:modeControl];
    self.modeControl = modeControl;

    y += 38;

    // 値入力欄。モードによって役割が変わる:
    //   完全一致: 検索する値
    //   範囲: 左半分=最小値・右半分=最大値
    //   不明値: 増減量指定の条件を選んだ時だけ使う増減量入力欄(右半分は条件選択ボタン)
    UITextField *valueField = [[UITextField alloc] initWithFrame:CGRectMake(pad, y, width - pad * 2, 34)];
    valueField.placeholder = @"Search value";
    valueField.backgroundColor = [UIColor colorWithWhite:1 alpha:0.1];
    valueField.textColor = [UIColor whiteColor];
    valueField.borderStyle = UITextBorderStyleRoundedRect;
    valueField.keyboardType = UIKeyboardTypeASCIICapable;
    valueField.returnKeyType = UIReturnKeySearch;
    valueField.delegate = self;
    [panel addSubview:valueField];
    self.valueField = valueField;

    UITextField *maxValueField = [[UITextField alloc] initWithFrame:CGRectMake(pad, y, width - pad * 2, 34)];
    maxValueField.placeholder = @"Max value";
    maxValueField.backgroundColor = [UIColor colorWithWhite:1 alpha:0.1];
    maxValueField.textColor = [UIColor whiteColor];
    maxValueField.borderStyle = UITextBorderStyleRoundedRect;
    maxValueField.keyboardType = UIKeyboardTypeASCIICapable;
    maxValueField.returnKeyType = UIReturnKeySearch;
    maxValueField.delegate = self;
    maxValueField.hidden = YES;
    [panel addSubview:maxValueField];
    self.maxValueField = maxValueField;

    UIButton *conditionButton = [UIButton buttonWithType:UIButtonTypeSystem];
    conditionButton.frame = maxValueField.frame;
    [self styleSecondaryButton:conditionButton];
    conditionButton.titleLabel.font = [UIFont systemFontOfSize:11 weight:UIFontWeightMedium];
    conditionButton.titleLabel.adjustsFontSizeToFitWidth = YES;
    [conditionButton addTarget:self action:@selector(conditionButtonTapped) forControlEvents:UIControlEventTouchUpInside];
    conditionButton.hidden = YES;
    [panel addSubview:conditionButton];
    self.conditionButton = conditionButton;
    [self updateConditionButtonTitle];

    y += 42;

    // 検索・絞込ボタン
    UIButton *searchButton = [UIButton buttonWithType:UIButtonTypeSystem];
    searchButton.frame = CGRectMake(pad, y, (width - pad * 3) / 2, 34);
    [searchButton setTitle:@"New Scan" forState:UIControlStateNormal];
    [self stylePrimaryButton:searchButton];
    [searchButton addTarget:self action:@selector(searchTapped) forControlEvents:UIControlEventTouchUpInside];
    [panel addSubview:searchButton];
    self.searchButton = searchButton;

    UIButton *narrowButton = [UIButton buttonWithType:UIButtonTypeSystem];
    narrowButton.frame = CGRectMake(CGRectGetMaxX(searchButton.frame) + pad, y, (width - pad * 3) / 2, 34);
    [narrowButton setTitle:@"Next Scan" forState:UIControlStateNormal];
    [self stylePrimaryButton:narrowButton];
    narrowButton.enabled = NO;
    [narrowButton addTarget:self action:@selector(narrowTapped) forControlEvents:UIControlEventTouchUpInside];
    [panel addSubview:narrowButton];
    self.narrowButton = narrowButton;

    y += 42;

    // アドレス直接指定(検索を介さず特定アドレスを候補一覧に追加し、変動追跡・編集を行う)
    UITextField *addressField = [[UITextField alloc] initWithFrame:CGRectMake(pad, y, width - pad * 3 - 70, 34)];
    addressField.placeholder = @"Hex address (0x)";
    addressField.backgroundColor = [UIColor colorWithWhite:1 alpha:0.1];
    addressField.textColor = [UIColor whiteColor];
    addressField.borderStyle = UITextBorderStyleRoundedRect;
    addressField.keyboardType = UIKeyboardTypeASCIICapable;
    addressField.autocapitalizationType = UITextAutocapitalizationTypeNone;
    addressField.autocorrectionType = UITextAutocorrectionTypeNo;
    addressField.returnKeyType = UIReturnKeyDone;
    addressField.delegate = self;
    [panel addSubview:addressField];
    self.addressField = addressField;

    UIButton *addAddressButton = [UIButton buttonWithType:UIButtonTypeSystem];
    addAddressButton.frame = CGRectMake(CGRectGetMaxX(addressField.frame) + pad, y, 70 - pad, 34);
    [addAddressButton setTitle:@"Add" forState:UIControlStateNormal];
    [self stylePrimaryButton:addAddressButton];
    [addAddressButton addTarget:self action:@selector(addAddressTapped) forControlEvents:UIControlEventTouchUpInside];
    [panel addSubview:addAddressButton];
    self.addAddressButton = addAddressButton;

    y += 42;

    // フリーズ全体トグル
    UIButton *freezeMaster = [UIButton buttonWithType:UIButtonTypeSystem];
    freezeMaster.frame = CGRectMake(pad, y, width - pad * 2, 34);
    [self stylePrimaryButton:freezeMaster];
    [freezeMaster addTarget:self action:@selector(freezeMasterTapped) forControlEvents:UIControlEventTouchUpInside];
    [panel addSubview:freezeMaster];
    self.freezeMasterButton = freezeMaster;
    [self updateFreezeMasterTitle];

    y += 42;

    // ステータス表示
    UILabel *status = [[UILabel alloc] initWithFrame:CGRectMake(pad, y, width - pad * 2, 18)];
    status.font = [UIFont systemFontOfSize:11];
    status.adjustsFontSizeToFitWidth = YES;
    status.minimumScaleFactor = 0.75;
    status.textColor = [UIColor lightGrayColor];
    status.text = @"Enter a value to scan";
    [panel addSubview:status];
    self.statusLabel = status;

    y += 22;

    // 結果テーブル
    UITableView *tableView = [[UITableView alloc] initWithFrame:CGRectMake(0, y, width, height - y) style:UITableViewStylePlain];
    tableView.backgroundColor = [UIColor clearColor];
    tableView.separatorColor = [UIColor colorWithWhite:1 alpha:0.1];
    tableView.dataSource = self;
    tableView.delegate = self;
    tableView.rowHeight = 46;
    tableView.autoresizingMask = UIViewAutoresizingFlexibleHeight | UIViewAutoresizingFlexibleWidth;
    [tableView registerClass:[MEResultCell class] forCellReuseIdentifier:kCellReuseID];
    [panel addSubview:tableView];
    self.tableView = tableView;

    UIActivityIndicatorView *spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    spinner.color = [UIColor whiteColor];
    spinner.center = CGPointMake(CGRectGetMidX(panel.bounds), CGRectGetMidY(panel.bounds));
    spinner.hidesWhenStopped = YES;
    [panel addSubview:spinner];
    self.spinner = spinner;
}

- (void)styleSecondaryButton:(UIButton *)button {
    button.backgroundColor = [UIColor colorWithWhite:1 alpha:0.12];
    button.tintColor = [UIColor whiteColor];
    button.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightMedium];
    button.titleLabel.adjustsFontSizeToFitWidth = YES;
    button.titleLabel.minimumScaleFactor = 0.75;
    button.layer.cornerRadius = 6;
}

- (void)stylePrimaryButton:(UIButton *)button {
    button.backgroundColor = [UIColor colorWithRed:0.2 green:0.5 blue:0.9 alpha:0.85];
    [button setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    button.tintColor = [UIColor whiteColor];
    button.titleLabel.font = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
    button.titleLabel.adjustsFontSizeToFitWidth = YES;
    button.titleLabel.minimumScaleFactor = 0.75;
    button.layer.cornerRadius = 6;
}

- (void)handlePanelPan:(UIPanGestureRecognizer *)pan {
    CGPoint translation = [pan translationInView:self.view];
    if (pan.state == UIGestureRecognizerStateChanged) {
        CGPoint center = self.panelView.center;
        center.x += translation.x;
        center.y += translation.y;
        self.panelView.center = center;
        [pan setTranslation:CGPointZero inView:self.view];
    } else if (pan.state == UIGestureRecognizerStateEnded) {
        [self clampViewToScreen:self.panelView];
    }
}

#pragma mark - 型選択

- (void)updateTypeButtonTitle {
    [self.typeButton setTitle:[NSString stringWithFormat:@"Type: %@ ▾", MEValueTypeName(self.currentType)] forState:UIControlStateNormal];
}

- (void)typeButtonTapped {
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"Select Type" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    sheet.popoverPresentationController.sourceView = self.typeButton;
    sheet.popoverPresentationController.sourceRect = self.typeButton.bounds;

    for (NSNumber *typeNumber in MEAllValueTypes()) {
        MEValueType type = typeNumber.integerValue;
        [sheet addAction:[UIAlertAction actionWithTitle:MEValueTypeName(type) style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
            self.currentType = type;
            [self updateTypeButtonTitle];
            if (type == MEValueTypeString && self.modeControl.selectedSegmentIndex != MESearchModeExact) {
                self.modeControl.selectedSegmentIndex = MESearchModeExact;
                [self updateModeLayout];
                self.statusLabel.text = @"Strings support exact scans only";
            }
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:sheet animated:YES completion:nil];
}

#pragma mark - 検索モード切り替え(完全一致/範囲/不明値)

- (void)modeControlChanged {
    if (self.modeControl.selectedSegmentIndex != MESearchModeExact && self.currentType == MEValueTypeString) {
        self.modeControl.selectedSegmentIndex = MESearchModeExact;
        self.statusLabel.text = @"Strings support exact scans only";
        return;
    }
    [self updateModeLayout];
}

- (void)updateModeLayout {
    MESearchMode mode = (MESearchMode)self.modeControl.selectedSegmentIndex;
    CGFloat fullWidth = self.valueField.superview.bounds.size.width;
    CGFloat pad = 10;
    CGFloat y = self.valueField.frame.origin.y;
    CGFloat h = self.valueField.frame.size.height;
    CGFloat halfWidth = (fullWidth - pad * 3) / 2;

    self.maxValueField.hidden = YES;
    self.conditionButton.hidden = YES;

    switch (mode) {
        case MESearchModeExact:
            self.valueField.frame = CGRectMake(pad, y, fullWidth - pad * 2, h);
            self.valueField.placeholder = @"Search value";
            [self.maxValueField resignFirstResponder];
            break;
        case MESearchModeRange:
            self.valueField.frame = CGRectMake(pad, y, halfWidth, h);
            self.valueField.placeholder = @"Min value";
            self.maxValueField.frame = CGRectMake(pad * 2 + halfWidth, y, halfWidth, h);
            self.maxValueField.hidden = NO;
            break;
        case MESearchModeUnknown:
            self.valueField.frame = CGRectMake(pad, y, halfWidth, h);
            self.valueField.placeholder = @"Delta";
            self.conditionButton.frame = CGRectMake(pad * 2 + halfWidth, y, halfWidth, h);
            self.conditionButton.hidden = NO;
            [self.maxValueField resignFirstResponder];
            break;
    }
    [self updateActionButtonTitles];
}

- (void)updateConditionButtonTitle {
    [self.conditionButton setTitle:MEEnglishChangeConditionName(self.currentChangeCondition) forState:UIControlStateNormal];
}

- (void)conditionButtonTapped {
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"Select Condition" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    sheet.popoverPresentationController.sourceView = self.conditionButton;
    sheet.popoverPresentationController.sourceRect = self.conditionButton.bounds;

    MEChangeCondition allConditions[] = {
        MEChangeConditionIncreased, MEChangeConditionDecreased,
        MEChangeConditionChanged, MEChangeConditionUnchanged,
        MEChangeConditionIncreasedBy, MEChangeConditionDecreasedBy,
    };
    for (NSUInteger i = 0; i < sizeof(allConditions) / sizeof(allConditions[0]); i++) {
        MEChangeCondition condition = allConditions[i];
        [sheet addAction:[UIAlertAction actionWithTitle:MEEnglishChangeConditionName(condition) style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
            self.currentChangeCondition = condition;
            [self updateConditionButtonTitle];
            self.valueField.placeholder = MEChangeConditionNeedsDelta(condition) ? @"Delta" : @"Not required";
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:sheet animated:YES completion:nil];
}

#pragma mark - 検索・絞込

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    [textField resignFirstResponder];
    if (textField == self.addressField) {
        [self addAddressTapped];
    } else {
        [self searchTapped];
    }
    return YES;
}

- (void)setUIBusy:(BOOL)busy {
    self.isBusy = busy;
    self.searchButton.enabled = !busy;
    self.narrowButton.enabled = !busy && self.matches.count > 0;
    self.typeButton.enabled = !busy;
    if (busy) {
        [self.spinner startAnimating];
    } else {
        [self.spinner stopAnimating];
    }
}

#pragma mark - アドレス直接指定

- (void)addAddressTapped {
    [self.addressField resignFirstResponder];

    NSString *text = [self.addressField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    if ([text hasPrefix:@"0x"] || [text hasPrefix:@"0X"]) {
        text = [text substringFromIndex:2];
    }
    if (text.length == 0) {
        self.statusLabel.text = @"Enter an address";
        return;
    }

    const char *cstr = text.UTF8String;
    char *endPtr = NULL;
    mach_vm_address_t address = (mach_vm_address_t)strtoull(cstr, &endPtr, 16);
    BOOL consumedAnyDigit = endPtr != cstr;
    BOOL consumedAllInput = endPtr != NULL && *endPtr == '\0';
    if (!consumedAnyDigit || !consumedAllInput) {
        self.statusLabel.text = @"Invalid address (use hexadecimal)";
        return;
    }

    MEValueType type = self.currentType;
    NSMutableArray<MEMatch *> *updated = [self.matches mutableCopy] ?: [NSMutableArray array];
    // 同一アドレス・型が既にあれば重複追加しない。
    for (MEMatch *existing in updated) {
        if (existing.address == address && existing.type == type) {
            self.statusLabel.text = @"Address already added";
            return;
        }
    }
    MEMatch *newMatch = [[MEMatch alloc] initWithAddress:address type:type];
    if (type != MEValueTypeString) {
        // 不明値検索モードで絞込に混ぜても破綻しないよう、追加時点の値をスナップショットにしておく。
        NSString *currentValue = [[MemScanner sharedScanner] readValueStringAtAddress:address type:type];
        if (currentValue) {
            newMatch.snapshotValue = strtod(currentValue.UTF8String, NULL);
        }
    }
    [updated insertObject:newMatch atIndex:0];
    self.matches = updated;
    [self.tableView reloadData];
    self.narrowButton.enabled = self.matches.count > 0;
    self.statusLabel.text = [NSString stringWithFormat:@"Added 0x%llx", address];
}

- (void)updateActionButtonTitles {
    MESearchMode mode = (MESearchMode)self.modeControl.selectedSegmentIndex;
    [self.searchButton setTitle:(mode == MESearchModeUnknown) ? @"Start Scan" : @"New Scan" forState:UIControlStateNormal];
}

- (void)searchTapped {
    [self.valueField resignFirstResponder];
    [self.maxValueField resignFirstResponder];

    MESearchMode mode = (MESearchMode)self.modeControl.selectedSegmentIndex;
    NSString *value = self.valueField.text ?: @"";
    NSString *maxValue = self.maxValueField.text ?: @"";
    if (mode == MESearchModeExact && value.length == 0) {
        self.statusLabel.text = @"Enter a value";
        return;
    }
    if (mode == MESearchModeRange && (value.length == 0 || maxValue.length == 0)) {
        self.statusLabel.text = @"Enter minimum and maximum values";
        return;
    }
    MEValueType type = self.currentType;
    BOOL fullScan = self.fullScanSwitch.isOn;

    [self setUIBusy:YES];
    self.statusLabel.text = (mode == MESearchModeUnknown) ? @"Scanning…" : @"Searching…";

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSArray<MEMatch *> *results;
        switch (mode) {
            case MESearchModeExact:
                results = [[MemScanner sharedScanner] scanForValueString:value type:type fullScan:fullScan];
                break;
            case MESearchModeRange:
                results = [[MemScanner sharedScanner] scanForRangeMin:value max:maxValue type:type fullScan:fullScan];
                break;
            case MESearchModeUnknown:
                results = [[MemScanner sharedScanner] captureAllValuesOfType:type fullScan:fullScan];
                break;
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            self.matches = results;
            [self.tableView reloadData];
            BOOL capped = mode == MESearchModeUnknown && results.count >= MEMaxUnknownScanCandidates;
            self.statusLabel.text = capped
                ? [NSString stringWithFormat:@"%lu captured (limit reached)", (unsigned long)results.count]
                : [NSString stringWithFormat:@"%lu matches", (unsigned long)results.count];
            [self setUIBusy:NO];
        });
    });
}

- (void)narrowTapped {
    [self.valueField resignFirstResponder];
    [self.maxValueField resignFirstResponder];

    if (self.matches.count == 0) return;

    MESearchMode mode = (MESearchMode)self.modeControl.selectedSegmentIndex;
    NSString *value = self.valueField.text ?: @"";
    NSString *maxValue = self.maxValueField.text ?: @"";
    MEChangeCondition condition = self.currentChangeCondition;
    if (mode == MESearchModeExact && value.length == 0) return;
    if (mode == MESearchModeRange && (value.length == 0 || maxValue.length == 0)) return;
    if (mode == MESearchModeUnknown && MEChangeConditionNeedsDelta(condition) && value.length == 0) {
        self.statusLabel.text = @"Enter a delta";
        return;
    }

    NSArray<MEMatch *> *previous = self.matches;
    [self setUIBusy:YES];
    self.statusLabel.text = @"Filtering…";

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSArray<MEMatch *> *results;
        switch (mode) {
            case MESearchModeExact:
                results = [[MemScanner sharedScanner] narrowMatches:previous valueString:value];
                break;
            case MESearchModeRange:
                results = [[MemScanner sharedScanner] narrowMatchesForRange:previous min:value max:maxValue];
                break;
            case MESearchModeUnknown:
                results = [[MemScanner sharedScanner] narrowMatchesByChange:previous condition:condition deltaString:value];
                break;
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            self.matches = results;
            [self.tableView reloadData];
            self.statusLabel.text = [NSString stringWithFormat:@"%lu matches remaining", (unsigned long)results.count];
            [self setUIBusy:NO];
        });
    });
}

- (void)reloadResultsPreservingSelection {
    [self.tableView reloadData];
}

#pragma mark - フリーズ

- (void)updateFreezeMasterTitle {
    BOOL running = FreezeManager.sharedManager.isRunning;
    [self.freezeMasterButton setTitle:running ? @"Freeze ON (tap to stop)" : @"Freeze OFF (tap to start)" forState:UIControlStateNormal];
    self.freezeMasterButton.backgroundColor = running
        ? [UIColor colorWithRed:0.9 green:0.3 blue:0.2 alpha:0.85]
        : [UIColor colorWithRed:0.2 green:0.5 blue:0.9 alpha:0.85];
}

- (void)freezeMasterTapped {
    FreezeManager.sharedManager.running = !FreezeManager.sharedManager.isRunning;
    [self updateFreezeMasterTitle];
}

#pragma mark - UITableViewDataSource / Delegate

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.matches.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    MEResultCell *cell = [tableView dequeueReusableCellWithIdentifier:kCellReuseID forIndexPath:indexPath];
    MEMatch *match = self.matches[indexPath.row];
    cell.delegate = self;
    NSString *currentValue = [[MemScanner sharedScanner] readValueStringAtAddress:match.address type:match.type] ?: @"?";
    BOOL frozen = [FreezeManager.sharedManager entryForAddress:match.address] != nil;
    [cell configureWithMatch:match currentValueString:currentValue frozen:frozen];
    return cell;
}

#pragma mark - MEResultCellDelegate

- (void)resultCell:(MEResultCell *)cell didCommitValueString:(NSString *)valueString {
    MEMatch *match = cell.match;
    if (!match) return;
    BOOL ok = [[MemScanner sharedScanner] writeValueString:valueString type:match.type atAddress:match.address];
    if (ok) {
        MEFreezeEntry *frozenEntry = [FreezeManager.sharedManager entryForAddress:match.address];
        if (frozenEntry) {
            frozenEntry.valueString = valueString;
        }
        self.statusLabel.text = @"Write successful";
    } else {
        self.statusLabel.text = @"Write failed";
    }
}

- (void)resultCellDidToggleFreeze:(MEResultCell *)cell {
    MEMatch *match = cell.match;
    if (!match) return;

    if ([FreezeManager.sharedManager entryForAddress:match.address]) {
        [FreezeManager.sharedManager removeEntryForAddress:match.address];
        cell.frozen = NO;
    } else {
        NSString *value = [[MemScanner sharedScanner] readValueStringAtAddress:match.address type:match.type] ?: @"0";
        [FreezeManager.sharedManager addAddress:match.address type:match.type valueString:value];
        cell.frozen = YES;
    }
}

@end
