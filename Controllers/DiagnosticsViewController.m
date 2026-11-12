#import "DiagnosticsViewController.h"
#import "GHDiagnostics.h"
#import "GHThemeManager.h"
#import "GHLocalization.h"

@interface DiagnosticsViewController ()
@property (nonatomic, strong) UITextView *textView;
@property (nonatomic, strong) UIButton *clearButton;
@end

@implementation DiagnosticsViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = GHL(@"Журнал ошибок");

    self.textView = [[UITextView alloc] initWithFrame:CGRectZero];
    self.textView.editable = NO;
    self.textView.font = [UIFont fontWithName:@"Courier" size:12] ?: [UIFont systemFontOfSize:12];
    [self.view addSubview:self.textView];

    self.clearButton = GHMakeButton(GHButtonStyleSecondary);
    [self.clearButton setTitle:GHL(@"Очистить") forState:UIControlStateNormal];
    [self.clearButton addTarget:self action:@selector(clearTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:self.clearButton];

    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:GHL(@"Копировать")
                                                                              style:UIBarButtonItemStyleBordered
                                                                             target:self
                                                                             action:@selector(copyTapped)];
    [self applyTheme];
    [self reloadText];
}

- (void)applyTheme {
    self.view.backgroundColor = GHUsesLegacyLook() ? GHLegacyGroupBackgroundColor() : GHBackgroundColor();
    self.textView.backgroundColor = GHCellBackgroundColor();
    self.textView.textColor = GHPrimaryTextColor();
    if (GHUsesLegacyLook()) GHStyleLegacyCard(self.textView);
    GHStyleButton(self.clearButton, GHButtonStyleSecondary);
}

- (void)viewWillLayoutSubviews {
    [super viewWillLayoutSubviews];
    CGRect bounds = self.view.bounds;
    CGFloat inset = 10;
    self.clearButton.frame = CGRectMake(inset, bounds.size.height - 44 - inset, bounds.size.width - inset * 2, 44);
    self.textView.frame = CGRectMake(inset, inset, bounds.size.width - inset * 2, bounds.size.height - 44 - inset * 3);
}

- (void)reloadText {
    self.textView.text = [GHDiagnostics reportText];
}

- (void)copyTapped {
    [UIPasteboard generalPasteboard].string = [GHDiagnostics reportText];
    self.navigationItem.rightBarButtonItem.title = GHL(@"Скопировано");
}

- (void)clearTapped {
    [GHDiagnostics clear];
    [self reloadText];
}

@end
