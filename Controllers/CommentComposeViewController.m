#import "CommentComposeViewController.h"
#import "GHAPIClient.h"
#import "GHCompat.h"
#import "GHThemeManager.h"
#import "GHLocalization.h"

@interface CommentComposeViewController ()
@property (nonatomic, strong) UITextView *textView;
@property (nonatomic, strong) UILabel *placeholderLabel;
@property (nonatomic, strong) UIBarButtonItem *sendItem;
@property (nonatomic, strong) UIActivityIndicatorView *spinner;
@property (nonatomic, assign) CGFloat keyboardOverlap;
@property (nonatomic, assign) BOOL sending;
@end

@implementation CommentComposeViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = GHL(@"Комментарий");
    self.view.backgroundColor = GHCellBackgroundColor();

    self.textView = [[UITextView alloc] initWithFrame:self.view.bounds];
    self.textView.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    self.textView.font = [UIFont systemFontOfSize:16];
    self.textView.backgroundColor = GHCellBackgroundColor();
    self.textView.textColor = GHPrimaryTextColor();
    self.textView.delegate = self;
    [self.view addSubview:self.textView];

    self.placeholderLabel = [[UILabel alloc] initWithFrame:CGRectMake(8, 8, self.view.bounds.size.width - 16, 22)];
    self.placeholderLabel.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    self.placeholderLabel.backgroundColor = [UIColor clearColor];
    self.placeholderLabel.font = [UIFont systemFontOfSize:16];
    self.placeholderLabel.textColor = GHSecondaryTextColor();
    self.placeholderLabel.text = GHL(@"Напишите комментарий (поддерживается Markdown)");
    self.placeholderLabel.userInteractionEnabled = NO;
    [self.textView addSubview:self.placeholderLabel];

    self.spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:GHSpinnerStyle()];
    self.spinner.hidesWhenStopped = YES;
    self.sendItem = [[UIBarButtonItem alloc] initWithTitle:GHL(@"Отправить")
                                                     style:UIBarButtonItemStyleDone
                                                    target:self
                                                    action:@selector(send)];
    GHStyleNavigationTextBarButton(self.sendItem);
    self.sendItem.enabled = NO;
    self.navigationItem.rightBarButtonItem = self.sendItem;

    [[NSNotificationCenter defaultCenter] addObserver:self
                                              selector:@selector(keyboardWillShow:)
                                                  name:UIKeyboardWillShowNotification
                                                object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                              selector:@selector(keyboardWillHide:)
                                                  name:UIKeyboardWillHideNotification
                                                object:nil];
    [self layoutTextView];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    [self.textView becomeFirstResponder];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [self.textView resignFirstResponder];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    self.textView.delegate = nil;
}

- (void)layoutTextView {
    CGRect bounds = self.view.bounds;
    self.textView.frame = CGRectMake(0, 0, bounds.size.width, MAX(60, bounds.size.height - self.keyboardOverlap));
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [self layoutTextView];
}

- (void)keyboardWillShow:(NSNotification *)notification {
    CGRect keyboardFrame = GHKeyboardEndFrame(notification.userInfo);
    CGRect converted = [self.view convertRect:keyboardFrame fromView:nil];
    self.keyboardOverlap = MAX(0, CGRectGetMaxY(self.view.bounds) - CGRectGetMinY(converted));
    [self layoutTextView];
}

- (void)keyboardWillHide:(NSNotification *)notification {
    self.keyboardOverlap = 0;
    [self layoutTextView];
}

- (NSString *)trimmedText {
    return [self.textView.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

- (void)textViewDidChange:(UITextView *)textView {
    self.placeholderLabel.hidden = textView.text.length > 0;
    self.sendItem.enabled = !self.sending && [self trimmedText].length > 0;
}

- (void)setSending:(BOOL)sending {
    _sending = sending;
    self.textView.editable = !sending;
    self.navigationItem.hidesBackButton = sending;
    if (sending) {
        [self.spinner startAnimating];
        self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithCustomView:self.spinner];
    } else {
        [self.spinner stopAnimating];
        self.navigationItem.rightBarButtonItem = self.sendItem;
        self.sendItem.enabled = [self trimmedText].length > 0;
    }
}

- (void)send {
    NSString *body = [self trimmedText];
    if (body.length == 0 || self.sending) return;
    if (self.ownerLogin.length == 0 || self.repoName.length == 0 || self.number <= 0) return;

    [self setSending:YES];
    __weak typeof(self) weakSelf = self;
    [[GHAPIClient sharedClient] createCommentForOwner:self.ownerLogin
                                                 repo:self.repoName
                                               number:self.number
                                                 body:body
                                           completion:^(id jsonObject, NSError *error) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (strongSelf == nil) return;
        [strongSelf setSending:NO];

        if (error || ![jsonObject isKindOfClass:[NSDictionary class]]) {
            NSString *message = error.localizedDescription ?: GHL(@"Не удалось отправить комментарий.");
            if (error.code == 403 || error.code == 404) {
                message = [message stringByAppendingFormat:@"\n\n%@",
                           GHL(@"Возможно, у вашего токена нет прав на комментарии. Для classic-токена нужен scope «public_repo» (или «repo» для приватных репозиториев), для fine-grained — разрешение «Issues: Read and write» или «Pull requests: Read and write».")];
            }
            UIAlertView *alert = [[UIAlertView alloc] initWithTitle:GHL(@"Ошибка")
                                                             message:message
                                                            delegate:nil
                                                   cancelButtonTitle:@"OK"
                                                   otherButtonTitles:nil];
            [alert show];
            return;
        }

        if (strongSelf.postedHandler) strongSelf.postedHandler(jsonObject);
        [strongSelf.navigationController popViewControllerAnimated:YES];
    }];
}

@end
