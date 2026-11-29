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
        .borderRadius(12)
        .constraintSize({ minHeight: 48 })
        .width('100%')
        .enabled(!this.locked)
        .onSubmit((): void => this.getUIContext().getFocusController().clearFocus())
        .onChange((value: string): void => this.onValueChange(value))
      if (this.error !== '') {
        Text(this.error).fontSize(13).fontColor($r('app.color.danger'))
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

  build() {
    Button(this.label, { type: ButtonType.Normal })
      .fontSize(14)
      .fontWeight(this.selected ? FontWeight.Bold : FontWeight.Medium)
      .fontColor(this.selected ? $r('app.color.on_accent') : $r('app.color.ink'))
      .backgroundColor(this.selected ? $r('app.color.accent') : $r('app.color.field'))
      .borderRadius(12)
      .constraintSize({ minHeight: 48 })
      .width('100%')
      .enabled(!this.locked)
      .onClick((): void => this.onTap())
  }
}
