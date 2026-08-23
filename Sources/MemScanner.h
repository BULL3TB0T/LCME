#import <Foundation/Foundation.h>
#import <mach/mach.h>
#import "MEDefs.h"

NS_ASSUME_NONNULL_BEGIN

/// 1件のスキャン候補(アドレスと型)。値はキャッシュせず都度メモリから読み直す。
@interface MEMatch : NSObject
@property (nonatomic, assign) mach_vm_address_t address;
@property (nonatomic, assign) MEValueType type;
/// 不明値検索で使うスナップショット値。captureAllValuesOfType:や
/// narrowMatchesByChange:で「前回値」として更新される。他の検索方式では未使用。
@property (nonatomic, assign) double snapshotValue;
- (instancetype)initWithAddress:(mach_vm_address_t)address type:(MEValueType)type;
@end

/// 不明値検索で一度にキャプチャする候補数の上限。値を問わず全件が対象になるため、
/// 巨大な領域(特に全領域スキャン)でメモリを使い尽くさないよう上限を設けている。
FOUNDATION_EXPORT const NSUInteger MEMaxUnknownScanCandidates;

/// 自プロセス(mach_task_self)に対するメモリスキャン・読み書きを担当。
@interface MemScanner : NSObject

+ (instancetype)sharedScanner;

/// 新規スキャン。fullScan=NOの場合は書き込み可能な匿名(malloc系)領域のみを対象にする。
- (NSArray<MEMatch *> *)scanForValueString:(NSString *)valueString
                                       type:(MEValueType)type
                                   fullScan:(BOOL)fullScan;

/// 直前の候補群のうち、現在も指定値に一致するものだけを残す絞り込み検索。
- (NSArray<MEMatch *> *)narrowMatches:(NSArray<MEMatch *> *)previousMatches
                          valueString:(NSString *)valueString;

/// 新規スキャン(範囲指定)。min <= 値 <= max を満たす候補を探す。Stringには非対応(空配列を返す)。
/// 値が常に変動するステータス等、完全一致では狙いにくい対象向け。
- (NSArray<MEMatch *> *)scanForRangeMin:(NSString *)minString
                                     max:(NSString *)maxString
                                    type:(MEValueType)type
                                fullScan:(BOOL)fullScan;

/// 直前の候補群のうち、現在も指定範囲内にあるものだけを残す絞り込み検索(範囲指定)。
- (NSArray<MEMatch *> *)narrowMatchesForRange:(NSArray<MEMatch *> *)previousMatches
                                            min:(NSString *)minString
                                            max:(NSString *)maxString;

/// 不明値検索の起点: 値を問わず対象領域の全候補をそのままキャプチャする。Stringには非対応(空配列)。
/// 候補数が MEMaxUnknownScanCandidates を超えた場合はそこで打ち切る。
- (NSArray<MEMatch *> *)captureAllValuesOfType:(MEValueType)type fullScan:(BOOL)fullScan;

/// 直前候補の値の変化(増加/減少/変化/不変、または指定量ずつの増減)で絞り込む。
/// 返された候補のsnapshotValueは今回読み直した値に更新されるため、続けて絞り込みを重ねられる。
/// deltaStringはMEChangeConditionNeedsDelta()がYESを返す条件でのみ使用する。
- (NSArray<MEMatch *> *)narrowMatchesByChange:(NSArray<MEMatch *> *)previousMatches
                                     condition:(MEChangeCondition)condition
                                   deltaString:(nullable NSString *)deltaString;

/// 指定アドレスの現在値を表示用文字列として読み出す。読み取り失敗時はnil。
- (nullable NSString *)readValueStringAtAddress:(mach_vm_address_t)address type:(MEValueType)type;

/// 指定アドレスへ値を書き込む。成功したらYES。
- (BOOL)writeValueString:(NSString *)valueString type:(MEValueType)type atAddress:(mach_vm_address_t)address;

@end

NS_ASSUME_NONNULL_END
