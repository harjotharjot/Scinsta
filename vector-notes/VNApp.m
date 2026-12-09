#import <UIKit/UIKit.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <QuartzCore/QuartzCore.h>
#import "../noteful-presenter/vector/NFVectorCameraView.h"
#import "../noteful-presenter/vector/NFInkOutline.h"
#import <math.h>

typedef NS_ENUM(NSInteger, VNTool) { VNPen, VNHighlighter, VNEraser };

static NSArray<UIColor *> *VNColors(void) {
    return @[[UIColor colorWithRed:.10 green:.11 blue:.14 alpha:1],
        [UIColor colorWithRed:.10 green:.32 blue:.82 alpha:1],
        [UIColor colorWithRed:.80 green:.15 blue:.20 alpha:1],
        [UIColor colorWithRed:.52 green:.22 blue:.81 alpha:1],
        [UIColor colorWithRed:.96 green:.79 blue:.12 alpha:1],
        [UIColor colorWithRed:.12 green:.65 blue:.34 alpha:1]];
}
static UIColor *VNStrokeColor(NSDictionary *stroke) {
    NSArray *colors=VNColors();
    NSUInteger index=[stroke[@"color"] unsignedIntegerValue];
    UIColor *c=colors[MIN(index,colors.count-1)];
    return [c colorWithAlphaComponent:[stroke[@"marker"] boolValue] ? .30 : 1.0];
}
static CGPathRef VNOutline(NSArray *samples) CF_RETURNS_RETAINED {
    NSUInteger count=samples.count;
    if (!count) return NULL;
    // Keep the full stored stroke. For long gestures, sample evenly within
    // the existing engine's input limit, including the last point.
    NSUInteger n=MIN(count,2048);
    NSMutableData *data=[NSMutableData dataWithLength:n*sizeof(NFInkSample)];
    NFInkSample *buffer=data.mutableBytes;
    for (NSUInteger i=0;i<n;i++) {
        NSArray *p=samples[n==1?0:i*(count-1)/(n-1)];
        buffer[i]=(NFInkSample){CGPointMake([p[0] doubleValue],[p[1] doubleValue]),[p[2] doubleValue]};
    }
    return NFCreateInkOutline(buffer,n,NULL);
}
@interface VNCanvas : NFVectorCameraView
@property(nonatomic,copy) void (^pencilInput)(UITouch *, UIEvent *, NSInteger);
@end
@implementation VNCanvas
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    for (UITouch *t in touches) if (t.type==UITouchTypePencil && self.pencilInput) self.pencilInput(t,event,0);
}
- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    for (UITouch *t in touches) if (t.type==UITouchTypePencil && self.pencilInput) self.pencilInput(t,event,1);
}
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    for (UITouch *t in touches) if (t.type==UITouchTypePencil && self.pencilInput) self.pencilInput(t,event,2);
}
- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    for (UITouch *t in touches) if (t.type==UITouchTypePencil && self.pencilInput) self.pencilInput(t,event,3);
}
@end

@interface VNEditor : UIViewController <UIDocumentPickerDelegate,UIGestureRecognizerDelegate>
@end
@implementation VNEditor {
    VNCanvas *_canvas;
    UIStackView *_toolbar;
    UISegmentedControl *_tools, *_widths, *_palette;
    UILabel *_pageLabel;
    CAShapeLayer *_liveInk;
    NSMutableArray<NSArray *> *_samples;
    NSMutableArray<NSDictionary *> *_strokes;
    NSMutableArray<NSArray *> *_undo, *_redo;
    NSMutableDictionary<NSString *,NSArray *> *_pages;
    NSMutableDictionary<NSString *,NFVectorPaint *> *_paintCache;
    NSURL *_root, *_folder;
    NSString *_title;
    CGPDFDocumentRef _pdf;
    NFIndependentPage *_base;
    CGRect _model, _pinchStart, _panStart;
    CGPoint _anchor;
    CGSize _oldSize;
    NSUInteger _pageNumber, _pageCount, _revision, _previewRevision;
    NSUInteger _colorIndex;
    BOOL _presenting, _drawing, _previewPending;
    VNTool _tool;
    CADisplayLink *_inkTick;
    CFTimeInterval _lastPresent;
    NSMutableArray<NSNumber *> *_frameIntervals;
}
- (BOOL)prefersStatusBarHidden { return _presenting; }
- (BOOL)prefersHomeIndicatorAutoHidden { return _presenting; }
- (void)dealloc { if (_pdf) CGPDFDocumentRelease(_pdf); }
- (UIButton *)button:(NSString *)title action:(SEL)action {
    UIButton *b=[UIButton buttonWithType:UIButtonTypeSystem];
    [b setTitle:title forState:UIControlStateNormal];
    b.titleLabel.font=[UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    [b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return b;
}
- (void)alert:(NSString *)message {
    UIAlertController *a=[UIAlertController alertControllerWithTitle:@"VectorNotes" message:message preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor=UIColor.whiteColor;
    _canvas=[[VNCanvas alloc] initWithFrame:self.view.bounds device:MTLCreateSystemDefaultDevice()];
    if (!_canvas) { [self alert:@"Metal is unavailable on this device."]; return; }
    _canvas.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
    _canvas.multipleTouchEnabled=YES;
    [self.view addSubview:_canvas];
    // The same MTKView, two-in-flight driver and camera mailbox as the fixture.
    for (UIGestureRecognizer *g in [_canvas.gestureRecognizers copy]) [_canvas removeGestureRecognizer:g];
    UIPinchGestureRecognizer *pinch=[[UIPinchGestureRecognizer alloc] initWithTarget:self action:@selector(pinch:)];
    UIPanGestureRecognizer *pan=[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(pan:)];
    pan.maximumNumberOfTouches=1;pan.minimumNumberOfTouches=1;
    UITapGestureRecognizer *exit=[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(togglePresenter)];
    exit.numberOfTouchesRequired=3;
    for (UIGestureRecognizer *g in @[pinch,pan,exit]) {
        g.allowedTouchTypes=@[@(UITouchTypeDirect)];g.delegate=self;[_canvas addGestureRecognizer:g];
    }
    _liveInk=[CAShapeLayer layer]; _liveInk.fillColor=UIColor.blackColor.CGColor;
    _liveInk.fillRule=kCAFillRuleNonZero; [_canvas.layer addSublayer:_liveInk];
    __weak VNEditor *weakSelf=self;
    _canvas.pencilInput=^(UITouch *t,UIEvent *e,NSInteger phase){[weakSelf input:t event:e phase:phase];};
    _canvas.didPresentFrame=^(uint64_t revision,CFTimeInterval cameraTime,CFTimeInterval presented) {
        (void)cameraTime;
        VNEditor *s=weakSelf;if (!s||presented<=0) return;
        if (s->_previewRevision && revision>=s->_previewRevision && !s->_drawing) {
            s->_liveInk.path=NULL;s->_previewRevision=0;
        }
        if (s->_lastPresent && presented-s->_lastPresent<.25) {
            [s->_frameIntervals addObject:@((presented-s->_lastPresent)*1000)];
            if (s->_frameIntervals.count>10000) [s->_frameIntervals removeObjectsInRange:NSMakeRange(0,1000)];
        }
        s->_lastPresent=presented;
    };
    _frameIntervals=[NSMutableArray array];
    _inkTick=[CADisplayLink displayLinkWithTarget:self selector:@selector(updatePreview)];
    _inkTick.preferredFramesPerSecond=60;[_inkTick addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    _inkTick.paused=YES;
    _root=[[[NSFileManager defaultManager] URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].firstObject URLByAppendingPathComponent:@"Notebooks" isDirectory:YES];
    [NSFileManager.defaultManager createDirectoryAtURL:_root withIntermediateDirectories:YES attributes:nil error:nil];
    _paintCache=[NSMutableDictionary dictionary];
    _tools=[[UISegmentedControl alloc] initWithItems:@[@"Pen",@"Marker",@"Erase"]];_tools.selectedSegmentIndex=0;
    [_tools addTarget:self action:@selector(toolChanged) forControlEvents:UIControlEventValueChanged];
    _widths=[[UISegmentedControl alloc] initWithItems:@[@"S",@"M",@"L"]];_widths.selectedSegmentIndex=1;
    _palette=[[UISegmentedControl alloc] initWithItems:@[@"●",@"●",@"●",@"●",@"●",@"●"]];
    for(NSUInteger i=0;i<VNColors().count;i++) {
        UIImage *swatch=[[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(18,18)] imageWithActions:^(UIGraphicsImageRendererContext *c){
            [VNColors()[i] setFill];[[UIBezierPath bezierPathWithOvalInRect:CGRectMake(1,1,16,16)] fill];(void)c;
        }];
        [_palette setImage:[swatch imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal] forSegmentAtIndex:i];
    }
    _palette.selectedSegmentIndex=0;
    [_palette addTarget:self action:@selector(colorChanged) forControlEvents:UIControlEventValueChanged];
    _pageLabel=[UILabel new];_pageLabel.font=[UIFont monospacedDigitSystemFontOfSize:13 weight:UIFontWeightMedium];
    UIStackView *top=[[UIStackView alloc] initWithArrangedSubviews:@[[self button:@"Library" action:@selector(library)],_tools,_palette,_widths,[self button:@"Undo" action:@selector(undo)],[self button:@"Redo" action:@selector(redo)]]];
    UIStackView *bottom=[[UIStackView alloc] initWithArrangedSubviews:@[[self button:@"Import PDF" action:@selector(importPDF)],[self button:@"◀" action:@selector(previous)],_pageLabel,[self button:@"▶" action:@selector(next)],[self button:@"+ Page" action:@selector(addPage)],[self button:@"Fit" action:@selector(fit)],[self button:@"Present" action:@selector(togglePresenter)]]];
    for(UIStackView *row in @[top,bottom]) {row.spacing=8;row.alignment=UIStackViewAlignmentCenter;row.distribution=UIStackViewDistributionEqualSpacing;}
    _toolbar=[[UIStackView alloc] initWithArrangedSubviews:@[top,bottom]];
    _toolbar.axis=UILayoutConstraintAxisVertical;_toolbar.spacing=8;_toolbar.layoutMargins=UIEdgeInsetsMake(8,12,8,12);_toolbar.layoutMarginsRelativeArrangement=YES;
    _toolbar.backgroundColor=[UIColor colorWithWhite:1 alpha:.98];_toolbar.layer.cornerRadius=12;
    _toolbar.translatesAutoresizingMaskIntoConstraints=NO;[self.view addSubview:_toolbar];
    [NSLayoutConstraint activateConstraints:@[[_toolbar.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor constant:4],[_toolbar.leadingAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.leadingAnchor constant:8],[_toolbar.trailingAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.trailingAnchor constant:-8]]];
    NSString *last=[NSUserDefaults.standardUserDefaults stringForKey:@"lastNotebook"];
    if (last.length && [NSFileManager.defaultManager fileExistsAtPath:[[_root URLByAppendingPathComponent:last] URLByAppendingPathComponent:@"notes.json"].path]) [self openFolder:[_root URLByAppendingPathComponent:last]];
    else [self newNotebook:nil];
}
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    if (!_canvas) return;
    CGSize size=_canvas.bounds.size;
    if (!CGSizeEqualToSize(size,_oldSize)&&size.width>0&&size.height>0) { _oldSize=size;[self fit]; }
}
- (NSString *)pageKey { return [NSString stringWithFormat:@"%lu",(unsigned long)_pageNumber]; }
- (void)save {
    if (!_folder||!_pages||!_strokes) return;
    _pages[self.pageKey]=[_strokes copy];
    NSDictionary *data=@{@"title":_title?:@"Notebook",@"count":@(_pageCount),@"current":@(_pageNumber),@"pages":_pages};
    NSError *error=nil; NSData *json=[NSJSONSerialization dataWithJSONObject:data options:0 error:&error];
    if (!json||![json writeToURL:[_folder URLByAppendingPathComponent:@"notes.json"] options:NSDataWritingAtomic error:&error]) [self alert:error.localizedDescription?:@"Could not save notebook."];
}
- (void)newNotebook:(NSURL *)pdfURL {
    [self save];
    NSURL *folder=[_root URLByAppendingPathComponent:NSUUID.UUID.UUIDString isDirectory:YES];
    NSError *error=nil;
    if (![NSFileManager.defaultManager createDirectoryAtURL:folder withIntermediateDirectories:YES attributes:nil error:&error]) { [self alert:error.localizedDescription];return; }
    if (pdfURL && ![NSFileManager.defaultManager copyItemAtURL:pdfURL toURL:[folder URLByAppendingPathComponent:@"source.pdf"] error:&error]) { [self alert:error.localizedDescription];return; }
    _folder=folder;_title=pdfURL?pdfURL.lastPathComponent.stringByDeletingPathExtension:@"Untitled notebook";
    _pages=[NSMutableDictionary dictionary];_pageNumber=1;_pageCount=1;
    if (_pdf) {CGPDFDocumentRelease(_pdf);_pdf=NULL;}
    if (pdfURL) _pdf=CGPDFDocumentCreateWithURL((__bridge CFURLRef)[folder URLByAppendingPathComponent:@"source.pdf"]);
    if (pdfURL && !_pdf) {[self alert:@"The selected PDF could not be opened."];return;}
    if (_pdf) _pageCount=CGPDFDocumentGetNumberOfPages(_pdf);
    [NSUserDefaults.standardUserDefaults setObject:folder.lastPathComponent forKey:@"lastNotebook"];
    [self loadPage];[self save];
}
- (void)openFolder:(NSURL *)folder {
    [self save];NSData *raw=[NSData dataWithContentsOfURL:[folder URLByAppendingPathComponent:@"notes.json"]];
    NSDictionary *d=raw?[NSJSONSerialization JSONObjectWithData:raw options:0 error:nil]:nil;
    if (![d isKindOfClass:NSDictionary.class]) {[self alert:@"Could not read notebook."];return;}
    _folder=folder;_title=d[@"title"]?:@"Notebook";_pages=[d[@"pages"] mutableCopy]?:[NSMutableDictionary dictionary];
    _pageCount=MAX(1,[d[@"count"] unsignedIntegerValue]);_pageNumber=MAX(1,MIN(_pageCount,[d[@"current"] unsignedIntegerValue]));
    if (_pdf) {CGPDFDocumentRelease(_pdf);_pdf=NULL;}
    NSURL *pdf=[folder URLByAppendingPathComponent:@"source.pdf"];
    if ([NSFileManager.defaultManager fileExistsAtPath:pdf.path]) _pdf=CGPDFDocumentCreateWithURL((__bridge CFURLRef)pdf);
    [NSUserDefaults.standardUserDefaults setObject:folder.lastPathComponent forKey:@"lastNotebook"];
    [self loadPage];
}
- (void)loadPage {
    _drawing=NO;_liveInk.path=NULL;_previewRevision=0;
    _strokes=[_pages[self.pageKey] mutableCopy]?:[NSMutableArray array];
    _undo=[NSMutableArray array];_redo=[NSMutableArray array];[_paintCache removeAllObjects];
    CGPDFPageRef pdf=(_pdf&&_pageNumber<=CGPDFDocumentGetNumberOfPages(_pdf))?CGPDFDocumentGetPage(_pdf,_pageNumber):NULL;
    _model=CGRectMake(0,0,840,1080);
    if (pdf) {
        CGRect box=CGPDFPageGetBoxRect(pdf,kCGPDFCropBox);
        int rotation=CGPDFPageGetRotationAngle(pdf);
        if (abs(rotation)%180==90) box.size=CGSizeMake(box.size.height,box.size.width);
        if (box.size.width>0&&box.size.height>0) _model=CGRectMake(0,0,840,840*box.size.height/box.size.width);
    }
    NSError *error=nil;
    _base=[[NFIndependentPage alloc] initWithDevice:_canvas.device bounds:_model paper:UIColor.whiteColor.CGColor PDFPage:pdf ink:@[] error:&error];
    if (!_base) { [self alert:error.localizedDescription?:@"The page renderer could not be prepared."];return; }
    [self rebuild];[self fit];_pageLabel.text=[NSString stringWithFormat:@"%lu / %lu",(unsigned long)_pageNumber,(unsigned long)_pageCount];
}
- (NFVectorPaint *)paint:(NSDictionary *)stroke {
    NSString *key=stroke[@"id"];NFVectorPaint *paint=_paintCache[key];if (paint) return paint;
    CGPathRef outline=VNOutline(stroke[@"points"]);if (!outline) return nil;
    paint=[[NFVectorPaint alloc] initWithOutline:outline color:VNStrokeColor(stroke).CGColor clip:_model evenOdd:NO blend:NFVectorBlendNormal];
    CGPathRelease(outline);if (paint && key) _paintCache[key]=paint;return paint;
}
- (BOOL)rebuild {
    if (!_base) return NO;
    NSMutableArray *paints=[NSMutableArray arrayWithCapacity:_strokes.count];
    for (NSDictionary *s in _strokes) {NFVectorPaint *p=[self paint:s];if (!p) {[self alert:@"A stroke could not be rendered."];return NO;}[paints addObject:p];}
    NSError *error=nil;
    NFIndependentPage *scene=[_base pageByReplacingInk:paints error:&error];
    if (!scene||![_canvas installPage:scene revision:++_revision]) { [self alert:error.localizedDescription?:@"Could not render the edit."];return NO; }
    return YES;
}
- (void)fit {
    if (CGRectIsEmpty(_model)||!_canvas.bounds.size.width||!_canvas.bounds.size.height) return;
    CGSize s=_canvas.bounds.size;
    CGFloat top=_presenting?0:MAX(100,CGRectGetMaxY(_toolbar.frame)+8);
    CGFloat scale=MAX(.001,MIN(s.width/_model.size.width,MAX(1,s.height-top)/_model.size.height))*.98;
    CGFloat w=s.width/scale,h=s.height/scale;
    _canvas.viewport=CGRectMake((_model.size.width-w)/2,(_model.size.height-h)/2-top/(2*scale),w,h);
}
- (CGPoint)modelPoint:(CGPoint)p {
    CGRect v=_canvas.viewport;CGSize s=_canvas.bounds.size;
    return CGPointMake(v.origin.x+p.x*v.size.width/s.width,v.origin.y+p.y*v.size.height/s.height);
}
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)g { (void)g;return !_drawing; }
- (void)pinch:(UIPinchGestureRecognizer *)g {
    if (_drawing) return;CGPoint p=[g locationInView:_canvas];CGSize s=_canvas.bounds.size;
    CGPoint u=CGPointMake(p.x/s.width,p.y/s.height);
    if (g.state==UIGestureRecognizerStateBegan) {_pinchStart=_canvas.viewport;_anchor=[self modelPoint:p];}
    if (g.state!=UIGestureRecognizerStateBegan&&g.state!=UIGestureRecognizerStateChanged) return;
    CGFloat minW=_model.size.width/32,maxW=_model.size.width*3;
    CGFloat w=fmax(minW,fmin(maxW,_pinchStart.size.width/MAX(.01,g.scale)));
    CGFloat h=w*s.height/s.width;
    _canvas.viewport=CGRectMake(_anchor.x-u.x*w,_anchor.y-u.y*h,w,h);
}
- (void)pan:(UIPanGestureRecognizer *)g {
    if (_drawing) return;
    if (g.state==UIGestureRecognizerStateBegan) _panStart=_canvas.viewport;
    if (g.state!=UIGestureRecognizerStateBegan&&g.state!=UIGestureRecognizerStateChanged) return;
    CGPoint d=[g translationInView:_canvas];CGSize s=_canvas.bounds.size;
    _canvas.viewport=CGRectOffset(_panStart,-d.x*_panStart.size.width/s.width,-d.y*_panStart.size.height/s.height);
}
- (void)toolChanged { _tool=(VNTool)_tools.selectedSegmentIndex; }
- (void)colorChanged { _colorIndex=(NSUInteger)_palette.selectedSegmentIndex; }
- (CGFloat)diameter:(UITouch *)t {
    NSUInteger width=(NSUInteger)_widths.selectedSegmentIndex;
    CGFloat base=_tool==VNHighlighter?(CGFloat[]){9,16,26}[width]:(CGFloat[]){1.5,3,6}[width];
    if (_tool==VNPen && t.maximumPossibleForce>0) base*=.55+.9*MIN(1,t.force/t.maximumPossibleForce);
    return base;
}
- (void)rememberUndo {[_undo addObject:[_strokes copy]];if(_undo.count>100)[_undo removeObjectAtIndex:0];[_redo removeAllObjects];}
- (void)input:(UITouch *)touch event:(UIEvent *)event phase:(NSInteger)phase {
    if (phase==0) {
        CGPoint p=[self modelPoint:[touch locationInView:_canvas]];
        if (!CGRectContainsPoint(_model,p)||_previewRevision) return;
        _drawing=YES;_samples=[NSMutableArray array];_liveInk.path=NULL;_inkTick.paused=NO;
        if (_tool==VNEraser) [self rememberUndo];
    }
    if (!_drawing) return;
    if (phase==3) {
        if (_tool==VNEraser&&_undo.count) {_strokes=[_undo.lastObject mutableCopy];[_undo removeLastObject];[self rebuild];}
        _drawing=NO;_liveInk.path=NULL;_inkTick.paused=YES;return;
    }
    NSArray *points=[event coalescedTouchesForTouch:touch]?:@[touch];
    for (UITouch *t in points) {
        CGPoint p=[self modelPoint:[t locationInView:_canvas]];
        if (_tool==VNEraser) {
            CGFloat radius=15*_canvas.viewport.size.width/_canvas.bounds.size.width;
            CGRect probe=CGRectInset(CGRectMake(p.x,p.y,0,0),-radius,-radius);
            NSIndexSet *hit=[_strokes indexesOfObjectsPassingTest:^BOOL(NSDictionary *s,NSUInteger idx,BOOL *stop){
                (void)idx;(void)stop;
                NFVectorPaint *paint=[self paint:s];if(!paint||!CGRectIntersectsRect(CGPathGetPathBoundingBox(paint.outline),probe))return NO;
                if(CGPathContainsPoint(paint.outline,NULL,p,false))return YES;
                for(NSArray *sample in s[@"points"]) if(hypot([sample[0] doubleValue]-p.x,[sample[1] doubleValue]-p.y)<=radius+[sample[2] doubleValue]*.5)return YES;
                return NO;
            }];
            if(hit.count){[_strokes removeObjectsAtIndexes:hit];[self rebuild];}
        } else {
            NSArray *last=_samples.lastObject;
            if (last && hypot([last[0] doubleValue]-p.x,[last[1] doubleValue]-p.y)<.04) continue;
            [_samples addObject:@[@(p.x),@(p.y),@([self diameter:t])]];_previewPending=YES;
        }
    }
    if(phase==2){
        _drawing=NO;_inkTick.paused=YES;
        if(_tool!=VNEraser&&_samples.count){
            [self updatePreview];[self rememberUndo];
            NSDictionary *stroke=@{@"id":NSUUID.UUID.UUIDString,@"points":[_samples copy],@"color":@(_colorIndex),@"marker":@(_tool==VNHighlighter)};
            [_strokes addObject:stroke];
            if([self rebuild]) _previewRevision=_revision;else {_liveInk.path=NULL;_previewRevision=0;}
        }
        [self save];
    }
}
- (void)updatePreview {
    if (!_previewPending||!_samples.count||_tool==VNEraser)return;
    _previewPending=NO;CGPathRef outline=VNOutline(_samples);if(!outline)return;
    CGRect v=_canvas.viewport;CGSize s=_canvas.bounds.size;
    CGFloat sx=s.width/v.size.width,sy=s.height/v.size.height;
    CGAffineTransform t=CGAffineTransformMake(sx,0,0,sy,-v.origin.x*sx,-v.origin.y*sy);
    CGPathRef screen=CGPathCreateCopyByTransformingPath(outline,&t);
    [CATransaction begin];[CATransaction setDisableActions:YES];
    _liveInk.frame=_canvas.bounds;
    _liveInk.fillColor=VNStrokeColor(@{@"color":@(_colorIndex),@"marker":@(_tool==VNHighlighter)}).CGColor;
    _liveInk.path=screen;[CATransaction commit];CGPathRelease(screen);CGPathRelease(outline);
}
- (void)undo {if(!_undo.count||_drawing)return;[_redo addObject:[_strokes copy]];_strokes=[_undo.lastObject mutableCopy];[_undo removeLastObject];[self rebuild];[self save];}
- (void)redo {if(!_redo.count||_drawing)return;[_undo addObject:[_strokes copy]];_strokes=[_redo.lastObject mutableCopy];[_redo removeLastObject];[self rebuild];[self save];}
- (void)previous {if(_pageNumber>1&&!_drawing){[self save];_pageNumber--;[self loadPage];[self save];}}
- (void)next {if(_pageNumber<_pageCount&&!_drawing){[self save];_pageNumber++;[self loadPage];[self save];}}
- (void)addPage {if(_drawing)return;[self save];_pageNumber=++_pageCount;[self loadPage];[self save];}
- (void)togglePresenter {
    if(_drawing)return;_presenting=!_presenting;_toolbar.hidden=_presenting;
    [self setNeedsStatusBarAppearanceUpdate];[self setNeedsUpdateOfHomeIndicatorAutoHidden];[self fit];
}
- (void)importPDF {
    UIDocumentPickerViewController *picker=[[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[UTTypePDF] asCopy:YES];
    picker.delegate=self;picker.allowsMultipleSelection=NO;[self presentViewController:picker animated:YES completion:nil];
}
- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    (void)controller;if(!urls.count)return;NSURL *url=urls.firstObject;BOOL access=[url startAccessingSecurityScopedResource];
    [self newNotebook:url];if(access)[url stopAccessingSecurityScopedResource];
}
- (void)library {
    [self save];
    UIAlertController *a=[UIAlertController alertControllerWithTitle:@"Notebooks" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    [a addAction:[UIAlertAction actionWithTitle:@"New notebook" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *x){[self newNotebook:nil];}]];
    NSArray *folders=[NSFileManager.defaultManager contentsOfDirectoryAtURL:_root includingPropertiesForKeys:nil options:NSDirectoryEnumerationSkipsHiddenFiles error:nil];
    for(NSURL *folder in folders){
        NSData *raw=[NSData dataWithContentsOfURL:[folder URLByAppendingPathComponent:@"notes.json"]];
        NSDictionary *d=raw?[NSJSONSerialization JSONObjectWithData:raw options:0 error:nil]:nil;
        if(![d isKindOfClass:NSDictionary.class])continue;
        [a addAction:[UIAlertAction actionWithTitle:d[@"title"]?:@"Notebook" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *x){[self openFolder:folder];}]];
    }
    [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    a.popoverPresentationController.sourceView=_toolbar;a.popoverPresentationController.sourceRect=_toolbar.bounds;
    [self presentViewController:a animated:YES completion:nil];
}
@end
@interface VNApp : UIResponder <UIApplicationDelegate>
@property(nonatomic,strong) UIWindow *window;
@end
@implementation VNApp
- (BOOL)application:(UIApplication *)app didFinishLaunchingWithOptions:(NSDictionary *)options {
    (void)app;(void)options;
    self.window=[[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    self.window.rootViewController=[VNEditor new];[self.window makeKeyAndVisible];return YES;
}
@end
int main(int argc,char **argv){@autoreleasepool{return UIApplicationMain(argc,argv,nil,NSStringFromClass(VNApp.class));}}
