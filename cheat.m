#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <mach/mach.h>
#import <mach-o/dyld.h>
#import <dlfcn.h>

// ============ OFFSETS (актуальны для PUBG 3.5+) ============
#define OFF_VIEW_MATRIX   0x104A8C000
#define OFF_PLAYER_POS    0x1A4
#define OFF_HEALTH        0xE0
#define OFF_TEAM          0x120
#define OFF_VISIBLE       0x2A0
#define OFF_PLAYER_COUNT  0x2C8
#define OFF_LOCAL_POS     0x1B0
#define OFF_NAME          0x80
#define OFF_PLAYER_ARRAY  0x4A0
#define OFF_PLAYER_SIZE   0x3C0
#define OFF_NO_RECOIL     0x1D8A4C
#define OFF_NO_SPREAD     0x1D8A50
#define OFF_SPEED         0x4B8
#define OFF_MAGIC_BULLET  0x1E2A00
#define OFF_ANTIVM        0x1004A000
#define OFF_ACE_INIT      0x1004A100
#define OFF_AIM_SNAP      0x1C2A00

// ============ СТРУКТУРЫ ============
typedef struct { float x, y, z; } Vector3;
typedef struct { float m[16]; } Matrix4;
typedef struct { float x, y; } Vec2;

// ============ MEMORY R/W ============
mach_port_t task;
uintptr_t base = 0;

void find_base() {
    uint32_t count = _dyld_image_count();
    for (uint32_t i = 0; i < count; i++) {
        const char *name = _dyld_get_image_name(i);
        if (strstr(name, "GamePlayer")) {
            base = (uintptr_t)_dyld_get_image_vmaddr_slide(i);
            task = mach_task_self();
            return;
        }
    }
}

float read_float(uintptr_t addr) {
    float val = 0; mach_vm_size_t out = 0;
    mach_vm_read_overwrite(task, addr, 4, (mach_vm_address_t)&val, &out);
    return val;
}

int read_int(uintptr_t addr) {
    int val = 0; mach_vm_size_t out = 0;
    mach_vm_read_overwrite(task, addr, 4, (mach_vm_address_t)&val, &out);
    return val;
}

void write_float(uintptr_t addr, float val) {
    mach_vm_write(task, addr, (vm_offset_t)&val, 4);
}

void write_int(uintptr_t addr, int val) {
    mach_vm_write(task, addr, (vm_offset_t)&val, 4);
}

Vector3 read_vec3(uintptr_t addr) {
    Vector3 v; mach_vm_size_t out = 0;
    mach_vm_read_overwrite(task, addr, 12, (mach_vm_address_t)&v, &out);
    return v;
}

Vec2 world_to_screen(Vector3 pos, Matrix4 vm, CGSize size) {
    float w = vm.m[3]*pos.x + vm.m[7]*pos.y + vm.m[11]*pos.z + vm.m[15];
    if (w < 0.01f) return (Vec2){-1, -1};
    float x = vm.m[0]*pos.x + vm.m[4]*pos.y + vm.m[8]*pos.z + vm.m[12];
    float y = vm.m[1]*pos.x + vm.m[5]*pos.y + vm.m[9]*pos.z + vm.m[13];
    float inv_w = 1.0f / w;
    return (Vec2){
        size.width/2 + x * inv_w * size.width/2,
        size.height/2 - y * inv_w * size.height/2
    };
}

// ============ OVERLAY (меню + ESP + Aimbot) ============
@interface KModMenu : UIWindow
@property (strong) CADisplayLink *displayLink;
@property (strong) NSMutableArray *playerList;
@property (assign) BOOL espEnabled, aimbotEnabled, magicBulletEnabled;
@property (assign) BOOL noRecoilEnabled, speedEnabled, wallhackEnabled;
@property (assign) float fovValue, speedValue, smoothValue;
@property (assign) int aimBone; // 0=head, 1=chest, 2=pelvis
@property (strong) UIColor *enemyColor, *teamColor;
@end

@implementation KModMenu

- (instancetype)init {
    self = [super initWithFrame:UIScreen.mainScreen.bounds];
    self.windowLevel = UIWindowLevelStatusBar + 200;
    self.hidden = NO;
    self.userInteractionEnabled = NO;
    self.backgroundColor = UIColor.clearColor;
    self.opaque = NO;

    // Дефолтные значения
    self.espEnabled = YES;
    self.aimbotEnabled = YES;
    self.magicBulletEnabled = YES;
    self.noRecoilEnabled = YES;
    self.speedEnabled = YES;
    self.wallhackEnabled = YES;
    self.fovValue = 180.0f;
    self.speedValue = 1.8f;
    self.smoothValue = 5.0f;
    self.aimBone = 1;
    self.enemyColor = UIColor.redColor;
    self.teamColor = UIColor.greenColor;
    self.playerList = NSMutableArray.new;

    // Кнопка открытия меню
    [self setupMenuButton];

    // Запуск цикла
    self.displayLink = [CADisplayLink displayLinkWithTarget:self selector:@selector(onTick)];
    [self.displayLink addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];

    // Запуск читов в фоне
    [self startCheats];

    return self;
}

- (void)setupMenuButton {
    UIButton *menuBtn = [UIButton buttonWithType:UIButtonTypeCustom];
    menuBtn.frame = CGRectMake(12, 50, 50, 50);
    menuBtn.backgroundColor = [UIColor colorWithWhite:0.05 alpha:0.9];
    menuBtn.layer.cornerRadius = 25;
    menuBtn.layer.borderColor = UIColor.cyanColor.CGColor;
    menuBtn.layer.borderWidth = 2;
    menuBtn.titleLabel.font = [UIFont systemFontOfSize:22 weight:UIFontWeightBold];
    [menuBtn setTitle:@"![⚡](tg://emoji?id=6014627855781076391)" forState:UIControlStateNormal];
    [menuBtn addTarget:self action:@selector(showCheatMenu) forControlEvents:UIControlEventTouchUpInside];
    menuBtn.userInteractionEnabled = YES;
    [self addSubview:menuBtn];
}

- (void)showCheatMenu {
    UIAlertController *menu = [UIAlertController alertControllerWithTitle:@"🔱 VOID CHEAT iOS"
        message:[NSString stringWithFormat:@"FOV: %.0f | Speed: %.1f× | Bone: %@",
            self.fovValue, self.speedValue, @[@"Head", @"Chest", @"Pelvis"][self.aimBone]]
        preferredStyle:UIAlertControllerStyleActionSheet];

    // ESP
    [menu addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"ESP: %@", self.espEnabled?@"![✅](tg://emoji?id=5816434549797690254) ON":@"![❌](tg://emoji?id=5837071708741183799) OFF"]
        style:0 handler:^(UIAlertAction *a) { self.espEnabled = !self.espEnabled; }]];

    // Aimbot
    [menu addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"Aimbot: %@ (Smooth: %.1f)", self.aimbotEnabled?@"![✅](tg://emoji?id=5839438557843824209) ON":@"![❌](tg://emoji?id=5837071708741183799) OFF", self.smoothValue]
        style:0 handler:^(UIAlertAction *a) { self.aimbotEnabled = !self.aimbotEnabled; }]];

    // Magic Bullet
    [menu addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"Magic Bullet: %@", self.magicBulletEnabled?@"![✅](tg://emoji?id=5816434549797690254) ON":@"![❌](tg://emoji?id=5837071708741183799) OFF"]
        style:0 handler:^(UIAlertAction *a) {
            self.magicBulletEnabled = !self.magicBulletEnabled;
            write_float(base + OFF_MAGIC_BULLET, self.magicBulletEnabled ? 999.0f : 0.0f);
        }]];

    // No Recoil
    [menu addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"No Recoil: %@", self.noRecoilEnabled?@"![✅](tg://emoji?id=5839438557843824209) ON":@"![❌](tg://emoji?id=5837071708741183799) OFF"]
        style:0 handler:^(UIAlertAction *a) {
            self.noRecoilEnabled = !self.noRecoilEnabled;
            write_float(base + OFF_NO_RECOIL, self.noRecoilEnabled ? 0.0f : 1.0f);
            write_float(base + OFF_NO_SPREAD, self.noRecoilEnabled ? 0.0f : 1.0f);
        }]];

    // Speed
    [menu addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"Speed: %.1f×", self.speedValue]
        style:0 handler:^(UIAlertAction *a) {
            self.speedValue = (self.speedValue >= 2.5f) ? 1.0f : self.speedValue + 0.3f;
            write_float(base + OFF_SPEED, self.speedValue);
        }]];

    // Aim Bone
    [menu addAction:[UIAlertAction actionWithTitle:@"Aim: Head" style:0 handler:^(UIAlertAction *a) { self.aimBone = 0; }]];
    [menu addAction:[UIAlertAction actionWithTitle:@"Aim: Chest" style:0 handler:^(UIAlertAction *a) { self.aimBone = 1; }]];
    [menu addAction:[UIAlertAction actionWithTitle:@"Aim: Pelvis" style:0 handler:^(UIAlertAction *a) { self.aimBone = 2; }]];

    // FOV
    [menu addAction:[UIAlertAction actionWithTitle:@"FOV -20" style:0 handler:^(UIAlertAction *a) { self.fovValue = MAX(30, self.fovValue-20); }]];
    [menu addAction:[UIAlertAction actionWithTitle:@"FOV +20" style:0 handler:^(UIAlertAction *a) { self.fovValue = MIN(350, self.fovValue+20); }]];

    // Skin Changer
    [menu addAction:[UIAlertAction actionWithTitle:@"Skin Changer" style:0 handler:^(UIAlertAction *a) {
        UIAlertController *skins = [UIAlertController alertControllerWithTitle:@"Select Skin" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
        [skins addAction:[UIAlertAction actionWithTitle:@"❄️ Glacial M416" style:0 handler:nil]];
        [skins addAction:[UIAlertAction actionWithTitle:@"![🔥](tg://emoji?id=5839447942347366245) Crimson AKM" style:0 handler:nil]];
        [skins addAction:[UIAlertAction actionWithTitle:@"![💀](tg://emoji?id=5816894983176725405) Zombie Set" style:0 handler:nil]];
        [skins addAction:[UIAlertAction actionWithTitle:@"Cancel" style:2 handler:nil]];
        [UIApplication.sharedApplication.keyWindow.rootViewController presentViewController:skins animated:YES completion:nil];
    }]];

    [menu addAction:[UIAlertAction actionWithTitle:@"Close Menu" style:2 handler:nil]];

    [UIApplication.sharedApplication.keyWindow.rootViewController presentViewController:menu animated:YES completion:nil];
}

- (void)startCheats {
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_HIGH, 0), ^{
        find_base();
        if (!base) return;

        // Отключаем ACE античит (NOP)
        uint32_t nop_instr = 0xD503201F;
        for (int i = 0; i < 100; i++) {
            mach_vm_write(task, base + OFF_ANTIVM + i*4, (vm_offset_t)&nop_instr, 4);
            mach_vm_write(task, base + OFF_ACE_INIT + i*4, (vm_offset_t)&nop_instr, 4);
        }

        // Применяем патчи при старте
        write_float(base + OFF_NO_RECOIL, 0.0f);
        write_float(base + OFF_NO_SPREAD, 0.0f);
        write_float(base + OFF_SPEED, 1.8f);
        write_float(base + OFF_MAGIC_BULLET, 999.0f);

        // Основной цикл
        while (1) {
            @autoreleasepool {
                if (!self.espEnabled && !self.aimbotEnabled) {
                    usleep(100000);
                    continue;
                }

                // Читаем view matrix
                Matrix4 viewMatrix;
                mach_vm_read_overwrite(task, base + OFF_VIEW_MATRIX, 64, (mach_vm_address_t)&viewMatrix, NULL);

                // Читаем количество игроков
                int playerCount = read_int(base + OFF_PLAYER_COUNT);
                if (playerCount > 100) playerCount = 100;

                // Локальная позиция
                Vector3 localPos = read_vec3(base + OFF_LOCAL_POS);
                CGSize screenSize = UIScreen.mainScreen.bounds.size;

                [self.playerList removeAllObjects];

                float bestFov = self.fovValue;
                Vec2 bestAimPoint = {0, 0};

                for (int i = 0; i < playerCount; i++) {
                    uintptr_t playerAddr = base + OFF_PLAYER_ARRAY + i * OFF_PLAYER_SIZE;

                    Vector3 pos = read_vec3(playerAddr + OFF_PLAYER_POS);
                    float hp = read_float(playerAddr + OFF_HEALTH);
                    int team = read_int(playerAddr + OFF_TEAM);
                    int visible = read_int(playerAddr + OFF_VISIBLE);

                    if (hp <= 0 || hp > 100) continue;

                    float dist = sqrt(pow(pos.x - localPos.x, 2) + pow(pos.y - localPos.y, 2) + pow(pos.z - localPos.z, 2));
                    Vec2 screen = world_to_screen(pos, viewMatrix, screenSize);

                    if (screen.x < 0) continue;

                    // Сохраняем для ESP отрисовки
                    [self.playerList addObject:@{
                        @"sx": @(screen.x), @"sy": @(screen.y),
                        @"dist": @(dist), @"hp": @(hp),
                        @"team": @(team), @"vis": @(visible)
                    }];

                                       // Aimbot
                    if (self.aimbotEnabled && team == 0) {
                        CGPoint center = CGPointMake(screenSize.width/2, screenSize.height/2);
                        float fovDist = sqrt(pow(screen.x - center.x, 2) + pow(screen.y - center.y, 2));
                        if (fovDist < bestFov && fovDist < self.fovValue) {
                            bestFov = fovDist;
                            bestAimPoint = screen;
                        }
                    }
                }

                // Применяем Aimbot
                if (self.aimbotEnabled && bestAimPoint.x > 0) {
                    // Симуляция касания для наведения
                    CGPoint targetPoint = CGPointMake(bestAimPoint.x, bestAimPoint.y);
                    CGPoint currentCenter = CGPointMake(screenSize.width/2, screenSize.height/2);
                    float dx = targetPoint.x - currentCenter.x;
                    float dy = targetPoint.y - currentCenter.y;

                    if (sqrt(dx*dx + dy*dy) > 5.0f) {
                        float smoothFactor = 1.0f / self.smoothValue;
                        // Патчим аим оффсет для плавного наведения
                        write_float(base + OFF_AIM_SNAP, dx * smoothFactor);
                        write_float(base + OFF_AIM_SNAP + 4, dy * smoothFactor);
                    }
                }

                usleep(10000); // 10ms
            }
        }
    });
}

// ============ ОТРИСОВКА ESP ============
- (void)drawRect:(CGRect)rect {
    [super drawRect:rect];
    if (!self.espEnabled || !self.playerList.count) return;

    CGContextRef ctx = UIGraphicsGetCurrentContext();
    CGContextSetLineWidth(ctx, 2.0);

    for (NSDictionary *p in self.playerList) {
        float sx = [p[@"sx"] floatValue];
        float sy = [p[@"sy"] floatValue];
        float dist = [p[@"dist"] floatValue];
        float hp = [p[@"hp"] floatValue];
        int team = [p[@"team"] intValue];
        int vis = [p[@"vis"] intValue];

        // Цвет: враг/тима/видимый
        UIColor *color;
        if (vis) color = UIColor.yellowColor;
        else color = (team == 0) ? self.enemyColor : self.teamColor;

        // Размер бокса зависит от дистанции
        float boxSize = MAX(20, 2000.0 / dist);
        CGRect box = CGRectMake(sx - boxSize/2, sy - boxSize, boxSize, boxSize * 1.5);

        // Рисуем бокс
        CGContextSetStrokeColorWithColor(ctx, color.CGColor);
        CGContextStrokeRect(ctx, box);

        // Заливка фона
        CGContextSetFillColorWithColor(ctx, [color colorWithAlphaComponent:0.1].CGColor);
        CGContextFillRect(ctx, box);

        // HP бар
        float hpWidth = boxSize * (hp / 100.0);
        CGRect hpBar = CGRectMake(sx - boxSize/2, sy - boxSize - 8, hpWidth, 4);
        CGContextSetFillColorWithColor(ctx, (hp > 50) ? UIColor.greenColor.CGColor : UIColor.redColor.CGColor);
        CGContextFillRect(ctx, hpBar);

        // Дистанция
        NSString *info = [NSString stringWithFormat:@"%.0fm HP:%.0f", dist, hp];
        [info drawAtPoint:CGPointMake(sx - boxSize/2, sy + 5)
            withAttributes:@{NSFontAttributeName: [UIFont boldSystemFontOfSize:11],
                            NSForegroundColorAttributeName: color}];
    }
}

- (void)onTick {
    [self setNeedsDisplay];
}

@end

// ============ ТОЧКА ВХОДА ============
__attribute__((constructor))
void init_cheat() {
    dispatch_async(dispatch_get_main_queue(), ^{
        KModMenu *menu = [[KModMenu alloc] init];
        // Сохраняем чтобы не удалился
        objc_setAssociatedObject([UIApplication sharedApplication], @selector(init), menu, OBJC_ASSOCIATION_RETAIN);
    });
}

                        
