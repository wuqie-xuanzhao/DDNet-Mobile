import curves from '@ohos.curves';

// 外观全局取值：强调色与 MiSans 开关经 AppStorage 传递。
// 注意（官方 arc-custom-env-property.md）：裸 AppStorage.get 无响应式，
// 组件 build 内必须用 @StorageProp 字段读取并计算，回调内即时取值才用 accentColorHex()。
// 0 = 跟随系统强调色（HarmonyOS 默认强调蓝）。

const DEFAULT_ACCENT = '#0A59F7';

export interface AccentPreset {
  label: string;
  desc: string;
  hex: string;
}

// 莫奈色系取睡莲池的柔和明度，莫兰迪色系压低彩度，三端保持同一组色值与名称。
export const ACCENT_PRESETS: AccentPreset[] = [
  { label: '莫奈蓝', desc: '睡莲池的柔蓝', hex: '#5B7FA6' },
  { label: '莫奈绿', desc: '花园的雾绿', hex: '#6A8F6B' },
  { label: '莫兰迪橙', desc: '低饱和陶土橙', hex: '#B07A5A' },
  { label: '莫兰迪紫', desc: '灰调暮紫', hex: '#8B7A9B' },
  { label: '莫奈粉', desc: '睡莲的雾粉', hex: '#C98C99' },
  { label: '莫奈青', desc: '池水的松石青', hex: '#5A9A96' },
  { label: '莫兰迪琥珀', desc: '灰调赭石琥珀', hex: '#B08E5C' },
  { label: '莫兰迪红', desc: '灰调砖红', hex: '#A65F5A' },
];

export function accentHexFor(index: number): string {
  if (index <= 0) {
    return DEFAULT_ACCENT;
  }
  const preset = ACCENT_PRESETS[(index - 1) % ACCENT_PRESETS.length];
  return preset?.hex ?? DEFAULT_ACCENT;
}

export function accentColorHex(): string {
  return accentHexFor(AppStorage.get<number>('lobbyAccent') ?? 0);
}

export function accentSelectedIndex(): number {
  return AppStorage.get<number>('lobbyAccent') ?? 0;
}

export function setAccentIndex(index: number): void {
  AppStorage.setOrCreate('lobbyAccent', index);
}

export function setUseMisans(value: boolean): void {
  AppStorage.setOrCreate('lobbyUseMisans', value);
}

export function oledDarkEnabled(): boolean {
  return AppStorage.get<boolean>('lobbyOledDark') ?? false;
}

export function setOledDark(value: boolean): void {
  AppStorage.setOrCreate('lobbyOledDark', value);
}

// 设计 Token：大厅各页统一取字号、圆角、间距与徽章尺寸，避免各文件裸数值漂移。
// 颜色仍走系统资源（sys.color.ohos_id_color_*）与强调色，保持跟随系统深浅色。
export const TOKEN_TITLE_SIZE = 24;
export const TOKEN_PAGE_TITLE_SIZE = 24;
export const TOKEN_SECTION_SIZE = 14;
export const TOKEN_ROW_TITLE_SIZE = 16;
export const TOKEN_ROW_SUBTITLE_SIZE = 12;
export const TOKEN_ROW_VALUE_SIZE = 13;
export const TOKEN_BODY_SIZE = 14;
export const TOKEN_CARD_RADIUS = 14;
export const TOKEN_CHIP_RADIUS = 16;
export const TOKEN_PAGE_PAD = 16;
export const TOKEN_ROW_PAD_X = 16;
export const TOKEN_ROW_PAD_Y = 12;
// 系统设置行高标尺（平板实测，密度 2.125 下换算）：单行 102px=48vp，双行 136px=64vp；
// 标题 16fp 行盒约 48px、副标题 14fp 约 35px，故单行内边距 13vp、双行块内边距 12vp。
export const TOKEN_ROW_HEIGHT_SINGLE = 48;
export const TOKEN_ROW_HEIGHT_DOUBLE = 64;
// 设置详情页切换位移：对齐系统设置 Navigation 默认转场（弹簧曲线滑入），前进自右侧、后退自左侧。
export const TOKEN_PAGE_SLIDE_X = 96;
// 滚动条避让通道：内容右侧内边距留白（卡片与滚动条之间）+ 容器外边距（滚动条与屏幕/分割线之间）。
// scrollBarMargin 需 API 20，本项目 API 16 不可用，只能以留白通道实现。
export const TOKEN_SCROLL_GAP = 12;
export const TOKEN_ROW_PAD_Y_SINGLE = 13;
// 开关行：原生 Toggle 布局盒高 71px(33.4vp)，48vp 行高下内边距只能取 7vp，固定行高会挤压 Toggle 渲染，禁用固定高改用内边距定高。
export const TOKEN_ROW_PAD_Y_SWITCH = 7;
export const TOKEN_ROW_PAD_Y_DOUBLE = 12;
export const TOKEN_BADGE_SIZE = 32;
export const TOKEN_CHEVRON_SIZE = 12;
export const TOKEN_CHIP_HEIGHT = 32;
// 胶囊内左右留白：内容不得贴半圆弧端部，图标与文字两侧各留此距。
export const TOKEN_CHIP_PAD_X = 12;
// 动效标尺：页面/展开类弹簧与底部_tab状态切换时长，全仓动画统一从此取曲线，禁止各文件裸写。
export const TOKEN_ANIM_TAB_DURATION_MS = 180;

export function lobbySpring(): ICurve {
  return curves.springMotion(0.45, 0.9);
}

export function lobbyPageSpring(): ICurve {
  return curves.springMotion(0.55, 0.9);
}
export const TOKEN_TOUCH_TARGET = 44;
export const TOKEN_TAB_LABEL_SIZE = 12;
// 宽屏（≥600vp，不限横竖屏）设置双栏时左列表固定宽，右详情自适应。
export const TOKEN_PANE_LIST_WIDTH = 320;
export const TOKEN_PANE_MIN_WIDTH = 600;
// 窄单栏（手机/竖屏小窗）内容最大宽度：平板竖屏不拉满全寬，详情居中。
export const TOKEN_CONTENT_MAX_WIDTH = 720;

// 字体：跟随「MiSans 字体」开关（AppStorage lobbyUseMisans），关闭时回落系统字体空串。
export function lobbyFont(useMisans: boolean): string {
  return useMisans ? 'MiSans' : '';
}

export function lobbyFontSemibold(useMisans: boolean): string {
  return useMisans ? 'MiSansSemibold' : '';
}