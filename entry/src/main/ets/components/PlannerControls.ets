import { DAY_MINUTES, currentMinute, formatDate, startOfBeijingWeek } from '../logic/BeijingTime';

// Dimensions in vp, typography in fp. Theme colors resolve from base/dark resources.
export class Ui {
  static readonly cardRadius: number = 20;
  static readonly controlRadius: number = 14;
  static readonly pad: number = 16;
  static readonly gap: number = 12;
  static readonly title: number = 18;
  static readonly body: number = 15;
  static readonly caption: number = 13;
  static readonly touch: number = 44;
  static readonly contentWidth: number = 980;
}

@Component
export struct PlannerField {
  @Prop label: string = '';
  @Prop value: string = '';
  @Prop hint: string = '';
  @Prop error: string = '';
  @Prop numeric: boolean = false;
  @Prop locked: boolean = false;
  onValueChange: (value: string) => void = (_value: string): void => {};

  build() {
    Column({ space: 6 }) {
      Text(this.label).fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink'))
      TextInput({ text: this.value, placeholder: this.hint })
        .type(this.numeric ? InputType.Number : InputType.Normal)
        .accessibilityText(this.label)
        .fontSize(16)
        .fontColor($r('app.color.ink'))
        .placeholderColor($r('app.color.muted'))
        .backgroundColor($r('app.color.field'))
        .border({ width: 1, color: this.error === '' ? $r('app.color.line') : $r('app.color.danger') })
        .borderRadius(Ui.controlRadius)
        .constraintSize({ minHeight: 48 })
        .width('100%')
        .enabled(!this.locked)
        .onSubmit((): void => this.getUIContext().getFocusController().clearFocus())
        .onChange((value: string): void => this.onValueChange(value))
      if (this.error !== '') {
        Text(this.error).fontSize(Ui.caption).fontColor($r('app.color.danger'))
      }
    }.alignItems(HorizontalAlign.Start).width('100%')
  }
}

@Component
export struct ChoiceButton {
  @Prop label: string = '';
  @Prop selected: boolean = false;
  @Prop locked: boolean = false;
  onTap: () => void = (): void => {};

  @Prop primary: boolean = false;
  @Prop danger: boolean = false;
  @Prop compact: boolean = false;

  build() {
    Button(this.label, { type: ButtonType.Normal })
      .fontSize(this.compact ? Ui.caption : Ui.body)
      .fontWeight(this.selected || this.primary ? FontWeight.Bold : FontWeight.Medium)
      .fontColor(this.danger ? $r('app.color.danger') : this.primary ? $r('app.color.on_accent') :
        this.selected ? $r('app.color.accent') : $r('app.color.ink'))
      .backgroundColor(this.danger ? $r('app.color.danger_surface') : this.primary ? $r('app.color.accent') :
        this.selected ? $r('app.color.accent_soft') : $r('app.color.field'))
      .borderRadius(Ui.controlRadius)
      .padding({ left: 6, right: 6 })
      .constraintSize({ minHeight: this.compact ? Ui.touch : 48 })
      .width('100%')
      .enabled(!this.locked)
      .onClick((): void => this.onTap())
  }
}

// Text actions size themselves to the label. Optional leading glyph, or just a 44 vp icon target.
@Component
export struct ActionButton {
  @Prop label: string = '';
  @Prop hint: string = '';
  icon: Resource = $r('app.media.ui_add');
  @Prop showIcon: boolean = false;
  @Prop locked: boolean = false;
  @Prop primary: boolean = false;
  @Prop danger: boolean = false;
  @Prop subdued: boolean = false;
  @Prop angle: number = 0;
  onTap: () => void = (): void => {};

  private tint(): Resource {
    return this.danger ? $r('app.color.danger') : this.primary ? $r('app.color.on_accent') :
      this.subdued ? $r('app.color.muted') : $r('app.color.accent');
  }

  build() {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 5 }) {
        if (this.showIcon || this.label === '') {
          Image(this.icon).width(this.label === '' ? 21 : 17).height(this.label === '' ? 21 : 17)
            .fillColor(this.tint()).rotate({ angle: this.angle }).accessibilityLevel('no')
        }
        if (this.label !== '') {
          Text(this.label).fontSize(14).fontWeight(FontWeight.Medium).fontColor(this.tint())
        }
      }.justifyContent(FlexAlign.Center)
    }
    .padding({ left: this.label === '' ? 0 : this.primary ? 14 : 8,
      right: this.label === '' ? 0 : this.primary ? 14 : 8 })
    .constraintSize({ minHeight: Ui.touch, minWidth: Ui.touch })
    .borderRadius(Ui.controlRadius)
    .backgroundColor(this.primary ? $r('app.color.accent') : Color.Transparent)
    .accessibilityText(this.hint !== '' ? this.hint : this.label)
    .enabled(!this.locked)
    .onClick((): void => this.onTap())
  }
}

@Component
export struct WeekSwitcher {
  @Prop weekStart: number = 0;
  @Prop caption: string = '';
  @Prop busy: boolean = false;
  @Prop disableNext: boolean = false;
  onMove: (delta: number) => void = (_delta: number): void => {};
  onToday: () => void = (): void => {};

  private range(): string {
    const start = formatDate(this.weekStart);
    const end = formatDate(this.weekStart + 6 * DAY_MINUTES);
    return start.replace(/-/g, '.') + ' – ' +
      (start.slice(0, 4) === end.slice(0, 4) ? end.slice(5) : end).replace(/-/g, '.');
  }

  build() {
    Row({ space: 4 }) {
      ActionButton({ icon: $r('app.media.ui_week'), angle: 180, hint: '上一周', locked: this.busy,
        onTap: (): void => this.onMove(-1) })
      Button({ type: ButtonType.Normal }) {
        Column({ space: 3 }) {
          Text(this.range()).fontSize(16).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
            .textAlign(TextAlign.Center)
          Text(this.caption + (this.weekStart === startOfBeijingWeek(currentMinute()) ? '' : '  ·  回到本周'))
            .fontSize(Ui.caption).fontColor($r('app.color.accent')).textAlign(TextAlign.Center)
        }.constraintSize({ minHeight: Ui.touch }).justifyContent(FlexAlign.Center)
      }.layoutWeight(1).padding(0).borderRadius(Ui.controlRadius).backgroundColor(Color.Transparent)
        .accessibilityText(this.range() + '，' + this.caption + '，回到本周')
        .enabled(!this.busy).onClick((): void => this.onToday())
      ActionButton({ icon: $r('app.media.ui_week'), hint: '下一周', locked: this.busy || this.disableNext,
        onTap: (): void => this.onMove(1) })
    }.width('100%').padding({ top: 6, bottom: 6, left: 4, right: 4 })
      .backgroundColor($r('app.color.glass_surface')).borderRadius(Ui.cardRadius)
      .border({ width: 1, color: $r('app.color.glass_border') })
  }
}

@Component
export struct PickerField {
  @Prop label: string = '';
  @Prop value: string = '';
  @Prop hint: string = '';
  @Prop error: string = '';
  @Prop locked: boolean = false;
  icon: Resource = $r('app.media.ui_clock');
  onValueChange: (text: string) => void = (_text: string): void => {};
  onPick: () => void = (): void => {};

  build() {
    Column({ space: 6 }) {
      Text(this.label).fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink'))
      Row() {
        TextInput({ text: this.value, placeholder: this.hint }).fontSize(16).fontColor($r('app.color.ink'))
          .layoutWeight(1).padding({ left: 12, right: 0 }).backgroundColor(Color.Transparent)
          .placeholderColor($r('app.color.muted')).accessibilityText(this.label)
          .enabled(!this.locked).onChange((value: string): void => this.onValueChange(value))
          .onSubmit((): void => this.getUIContext().getFocusController().clearFocus())
        ActionButton({ icon: this.icon, hint: '选择' + this.label, locked: this.locked, onTap: this.onPick })
      }.width('100%').constraintSize({ minHeight: 48 }).backgroundColor($r('app.color.field'))
        .border({ width: 1, color: this.error === '' ? $r('app.color.line') : $r('app.color.danger') })
        .borderRadius(Ui.controlRadius)
      if (this.error !== '') {
        Text(this.error).fontSize(Ui.caption).fontColor($r('app.color.danger'))
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
}

@Component
export struct SegmentedTabs {
  @Prop labels: string[] = [];
  @Prop selectedIndex: number = 0;
  @Prop locked: boolean = false;
  @Prop compact: boolean = false;
  onSelect: (index: number) => void = (_index: number): void => {};

  build() {
    Row({ space: 4 }) {
      ForEach(this.labels, (label: string, index: number) => {
        Button(label, { type: ButtonType.Normal })
          .fontSize(this.compact ? Ui.caption : 14)
          .fontWeight(this.selectedIndex === index ? FontWeight.Bold : FontWeight.Medium)
          .fontColor(this.selectedIndex === index ? $r('app.color.accent') : $r('app.color.muted'))
          .backgroundColor(this.selectedIndex === index ? $r('app.color.surface') : Color.Transparent)
          .borderRadius(Ui.controlRadius).layoutWeight(1)
          .padding({ top: 6, bottom: 6, left: 2, right: 2 })
          .constraintSize({ minHeight: Ui.touch })
          .accessibilityText(label + (this.selectedIndex === index ? '，已选中' : ''))
          .enabled(!this.locked)
          .onClick((): void => this.onSelect(index))
      }, (label: string): string => label)
    }.width('100%').padding(4).borderRadius(Ui.cardRadius).backgroundColor($r('app.color.field'))
  }
}
