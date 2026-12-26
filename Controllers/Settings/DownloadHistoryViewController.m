#import "DownloadHistoryViewController.h"
#import "DownloadManager.h"
#import "GHCompat.h"
#import "GHIconRenderer.h"
#import "GHLocalization.h"
#import "GHThemeManager.h"

static BOOL GHUsesGlossyDownloadLayout(void) {
    return kCFCoreFoundationVersionNumber >= kCFCoreFoundationVersionNumber_iOS_7_0 && GHUsesLegacyLook();
}

@interface GHDownloadHistoryCell : UITableViewCell
@end

@implementation GHDownloadHistoryCell

- (void)layoutSubviews {
    [super layoutSubviews];
    if (!GHUsesLegacyLook() && kCFCoreFoundationVersionNumber < kCFCoreFoundationVersionNumber_iOS_7_0) {
        static const NSInteger kGHFlatDeleteOverlayTag = 175410;
        for (UIView *sub in self.subviews) {
            if ([NSStringFromClass([sub class]) rangeOfString:@"DeleteConfirmation"].location != NSNotFound) {
                UILabel *overlay = (UILabel *)[sub viewWithTag:kGHFlatDeleteOverlayTag];
                if (!overlay) {
                    overlay = [[UILabel alloc] initWithFrame:sub.bounds];
                    overlay.tag = kGHFlatDeleteOverlayTag;
                    overlay.userInteractionEnabled = NO;
                    overlay.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
                    overlay.textAlignment = NSTextAlignmentCenter;
                    overlay.font = [UIFont systemFontOfSize:16];
                    overlay.textColor = [UIColor whiteColor];
                    overlay.backgroundColor = [UIColor colorWithRed:1.0 green:0.23 blue:0.19 alpha:1.0];
                    [sub addSubview:overlay];
                }
                overlay.frame = sub.bounds;
                overlay.text = GHL(@"Удалить");
                [sub bringSubviewToFront:overlay];
            }
        }
    }
    if (!GHUsesGlossyDownloadLayout()) return;

    CGFloat textRight = CGRectGetMaxX(self.contentView.bounds) - 12;
    if (self.accessoryView) {
        CGRect accessory = [self.contentView convertRect:self.accessoryView.bounds fromView:self.accessoryView];
        textRight = MIN(textRight, CGRectGetMinX(accessory) - 8);
    }
    for (UILabel *label in @[self.textLabel, self.detailTextLabel]) {
        CGRect frame = label.frame;
        frame.size.width = MIN(frame.size.width, MAX(0, textRight - CGRectGetMinX(frame)));
        label.frame = frame;
    }
}

@end

@interface DownloadHistoryViewController ()
@property (nonatomic, copy) NSArray *entries;
@property (nonatomic, strong) UIDocumentInteractionController *documentController;
@end

@implementation DownloadHistoryViewController

- (id)init {
    self = [super initWithStyle:UITableViewStylePlain];
    if (self) self.title = GHL(@"История загрузок");
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.tableView.tableFooterView = [[UIView alloc] initWithFrame:CGRectZero];
    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    [center addObserver:self selector:@selector(reloadHistory) name:GHDownloadHistoryDidChangeNotification object:nil];
    [center addObserver:self selector:@selector(reloadHistory) name:kGHThemeDidChangeNotification object:nil];
    [center addObserver:self selector:@selector(reloadHistory) name:kGHLanguageDidChangeNotification object:nil];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self reloadHistory];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)reloadHistory {
    self.title = GHL(@"История загрузок");
    if (GHUsesGlossyDownloadLayout()) {
        UILabel *title = (UILabel *)self.navigationItem.titleView;
        if (!title) {
            title = [[UILabel alloc] init];
            title.backgroundColor = [UIColor clearColor];
            title.textColor = [UIColor whiteColor];
            title.font = [UIFont boldSystemFontOfSize:17];
            title.textAlignment = NSTextAlignmentCenter;
            title.adjustsFontSizeToFitWidth = YES;
            title.minimumScaleFactor = 0.65;
            [title setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
        }
        title.text = self.title;
        [title sizeToFit];
        self.navigationItem.titleView = title;
    }
    self.entries = [[DownloadManager sharedManager] downloadHistory];
    if (self.entries.count == 0) [self setEditing:NO animated:NO];
    [self updateEditButton];
    GHApplyGroupedTableBackground(self.tableView);
    if (!GHUsesLegacyLook()) self.tableView.backgroundColor = GHCellBackgroundColor();
    self.tableView.separatorColor = GHSeparatorColor();
    self.tableView.separatorStyle = GHUsesLegacyLook() ? UITableViewCellSeparatorStyleNone : UITableViewCellSeparatorStyleSingleLine;
    [self.tableView reloadData];
}

- (void)toggleEditingMode {
    [self setEditing:!self.isEditing animated:YES];
    [self updateEditButton];
}

- (void)setEditing:(BOOL)editing animated:(BOOL)animated {
    [super setEditing:editing animated:animated];
    [self updateEditButton];
}

- (void)updateEditButton {
    if (self.entries.count == 0) {
        self.navigationItem.rightBarButtonItem = nil;
        return;
    }
    NSString *title = self.isEditing ? GHL(@"Готово") : GHL(@"Изменить");
    if (!GHUsesLegacyLook() && kCFCoreFoundationVersionNumber < kCFCoreFoundationVersionNumber_iOS_7_0) {
        UIBarButtonItem *existing = self.navigationItem.rightBarButtonItem;
        if ([existing.customView isKindOfClass:[UIButton class]]) {
            UIButton *button = (UIButton *)existing.customView;
            UIColor *tint = GHFlatAccentColor();
            [button setTitle:title forState:UIControlStateNormal];
            [button setTitleColor:tint forState:UIControlStateNormal];
            [button setTitleColor:[tint colorWithAlphaComponent:0.45] forState:UIControlStateHighlighted];
            [button sizeToFit];
            CGRect frame = button.frame;
            frame.size.height = 30;
            button.frame = frame;
            return;
        }
        self.navigationItem.rightBarButtonItem = GHMakeThemedTextBarButton(title, self, @selector(toggleEditingMode));
        return;
    }
    self.navigationItem.rightBarButtonItem = self.editButtonItem;
    GHStyleNavigationTextBarButton(self.editButtonItem);
    self.editButtonItem.title = title;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return MAX(self.entries.count, 1);
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    return self.entries.count > 0 ? 56 : GHEmptyStateRowHeight(tableView);
}

- (BOOL)hasFileForEntry:(NSDictionary *)entry {
    NSString *path = entry[@"path"];
    return path.length > 0 && [[NSFileManager defaultManager] fileExistsAtPath:path];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (self.entries.count == 0) {
        UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"NoDownloads"];
        if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"NoDownloads"];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        cell.backgroundColor = GHCellBackgroundColor();
        GHConfigureEmptyStateCell(cell, [GHIconRenderer fileZipIconWithColor:GHEmptyStateIconColor() size:64], GHL(@"Загрузок пока нет"));
        return cell;
    }

    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"Download"];
    if (!cell) cell = [[GHDownloadHistoryCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"Download"];
    NSDictionary *entry = self.entries[indexPath.row];
    BOOL available = [self hasFileForEntry:entry];
    cell.backgroundColor = GHCellBackgroundColor();
    cell.textLabel.text = entry[@"name"];
    cell.textLabel.textColor = available ? GHPrimaryTextColor() : GHSecondaryTextColor();
    cell.textLabel.lineBreakMode = NSLineBreakByTruncatingMiddle;
    cell.detailTextLabel.textColor = GHSecondaryTextColor();
    NSString *date = [GHMediumShortDateFormatter() stringFromDate:entry[@"date"]];
    NSString *size = GHFormattedDownloadSize([entry[@"size"] longLongValue]);
    cell.detailTextLabel.text = [NSString stringWithFormat:@"%@ · %@", date, available ? size : GHL(@"Файл перемещён или удалён")];
    cell.imageView.image = [GHIconRenderer fileZipIconWithColor:GHSecondaryTextColor() size:24];
    cell.selectionStyle = available ? UITableViewCellSelectionStyleBlue : UITableViewCellSelectionStyleNone;
    if (available) {
        GHApplyDisclosureIndicator(cell);
    } else {
        cell.accessoryView = nil;
        cell.accessoryType = UITableViewCellAccessoryNone;
    }
    return cell;
}

- (BOOL)tableView:(UITableView *)tableView canEditRowAtIndexPath:(NSIndexPath *)indexPath {
    return (NSUInteger)indexPath.row < self.entries.count;
}

- (NSString *)tableView:(UITableView *)tableView titleForDeleteConfirmationButtonForRowAtIndexPath:(NSIndexPath *)indexPath {
    return GHL(@"Удалить");
}

- (void)tableView:(UITableView *)tableView commitEditingStyle:(UITableViewCellEditingStyle)style forRowAtIndexPath:(NSIndexPath *)indexPath {
    if (style != UITableViewCellEditingStyleDelete || (NSUInteger)indexPath.row >= self.entries.count) return;
    NSError *error = nil;
    if (![[DownloadManager sharedManager] deleteDownload:self.entries[indexPath.row] error:&error]) {
        UIAlertView *alert = [[UIAlertView alloc] initWithTitle:GHL(@"Не удалось удалить файл")
                                                       message:error.localizedDescription delegate:nil
                                             cancelButtonTitle:@"OK" otherButtonTitles:nil];
        [alert show];
    }
}

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    if (self.entries.count > 0) GHStyleLegacyListRow(cell);
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if ((NSUInteger)indexPath.row >= self.entries.count) return;
    NSDictionary *entry = self.entries[indexPath.row];
    if (![self hasFileForEntry:entry]) {
        [self reloadHistory];
        return;
    }
    self.documentController = GHOpenDownloadedFile(entry[@"path"], self);
}

@end
