import { ActionButton, Ui } from './PlannerControls';
import { QwenRequest, parseReviewSummary } from '../data/QwenService';
import type { ReviewSummary, TaskDraft } from '../data/QwenService';
import type { PlanQuery } from '../logic/SmartPlan';
import { Priority } from '../model/PlannerModels';
import { currentMinute, parseBeijing } from '../logic/BeijingTime';

@Component
export struct QwenPanel {
  @Prop initiallyExpanded: boolean = false;
  @Prop planMode: boolean = false;
  @Prop @Watch('resetWeek') planEpoch: number = 0;
  buildQuery: (preferences: string) => PlanQuery | null = (_preferences: string): PlanQuery | null => null;
  onPlan: (query: PlanQuery, response: string) => void = (_query: PlanQuery, _response: string): void => {};
  onLocalPlan: () => void = (): void => {};
  @Prop reviewMode: boolean = false;
  @Prop totals: string = '';
  @Prop @Watch('resetWeek') weekStart: number = 0;
  @Prop locked: boolean = false;
  onUse: (draft: TaskDraft) => void = (_draft: TaskDraft): void => {};
  @State private expanded: boolean = false;
  @State private sentence: string = '';
  @State private waiting: boolean = false;
  @State private problem: string = '';
  @State private reviewSummary: ReviewSummary | null = null;
  @State private usedTotals: string = '';
  @State private draft: TaskDraft | null = null;
  private request: QwenRequest = new QwenRequest();
  private generation: number = 0;

  aboutToAppear(): void {
    this.expanded = this.planMode || this.initiallyExpanded;
  }

  aboutToDisappear(): void {
    this.stop();
  }

  private stop(): void {
    this.generation++;
    this.request.cancel();
    this.waiting = false;
    this.problem = '';
  }

  private resetWeek(): void {
    this.stop();
    if (this.planMode) {
      this.sentence = '';
    }
    this.reviewSummary = null;
    this.usedTotals = '';
  }

  private toggle(): void {
    this.stop();
    this.expanded = !this.expanded;
  }

  private async generate(): Promise<void> {
    if (this.locked || this.waiting) {
      return;
    }
    const input = this.reviewMode ? this.totals : this.sentence.trim();
    if (!input && !this.planMode) {
      return;
    }
    this.getUIContext().getFocusController().clearFocus();
    this.waiting = true;
    this.problem = '';
    const current = ++this.generation;
    try {
      if (this.planMode) {
        const query = this.buildQuery(input);
        if (query === null) {
          throw new Error('周计划未就绪，请重试。');
        }
        const response = await this.request.schedule(query.payload);
        if (current === this.generation) {
          this.onPlan(query, response);
        }
      } else if (this.reviewMode) {
        const text = await this.request.review(input);
        if (current === this.generation) {
          this.reviewSummary = parseReviewSummary(text);
          this.usedTotals = input;
        }
      } else {
        const task = await this.request.task(input);
        if (current === this.generation) {
          this.draft = task;
        }
      }
    } catch (error) {
      if (current === this.generation) {
        this.problem = (error as Error).message || '请求未完成，请稍后重试。';
      }
    } finally {
      if (current === this.generation) {
        this.waiting = false;
      }
    }
  }

  @Builder
  private preview(task: TaskDraft) {
    Column({ space: 6 }) {
      Text(task.name).fontSize(Ui.body).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
      Text(task.date + '  ' + task.time + ' 截止').fontSize(14).fontColor($r('app.color.ink'))
      Text(task.minutes + ' 分钟 · 优先级' + (task.priority === Priority.High ? '高' :
        task.priority === Priority.Low ? '低' : '普通')).fontSize(14).fontColor($r('app.color.ink'))
      if (task.defaults.length > 0) {
        Text(task.defaults.join('、') + '使用默认值').fontSize(Ui.caption).fontColor($r('app.color.muted'))
      }
      if (parseBeijing(task.date, task.time) <= currentMinute()) {
        Text('截止时间已过，请在保存前调整。').fontSize(Ui.caption).fontColor($r('app.color.danger'))
      }
      ActionButton({ label: '填入表单', primary: true, locked: this.waiting || this.locked,
        onTap: (): void => {
          this.onUse(task);
          this.expanded = false;
          this.draft = null;
        } })
    }.width('100%').alignItems(HorizontalAlign.Start).padding(12)
      .backgroundColor($r('app.color.field')).borderRadius(Ui.controlRadius)
  }

  private exampleTitle(): string {
    return this.planMode ? '排程示例' : this.reviewMode ? '复盘示例' : '任务示例';
  }

  private showExample(): void {
    const message = this.planMode ? '输入示例\n高数作业排在周一上午，英语复习排在周二晚上。\n\n输出示例\n周一 09:00–10:00  高数作业\n周二 19:00–20:00  英语复习\n\n说明\n可直接输入新任务或已有任务的排程偏好；已过去的时段不会排入，可切换到下周。' :
      this.reviewMode ?
        '输入示例（自动读取）\n本周专注 240 分钟，目标 300 分钟。\n\n输出示例\n本周完成目标的 80%，还差 60 分钟。\n下周多安排两次 30 分钟的专注。\n周三检查进度，及时调整后半周计划。' :
        '输入示例\n明晚八点前交高数作业，预计一小时，优先级高。\n\n输出示例\n高数作业\n明天 20:00 截止\n60 分钟 · 优先级高';
    this.getUIContext().showAlertDialog({
      title: this.exampleTitle(),
      message: message,
      confirm: { value: '知道了', action: (): void => {} }
    });
  }

  @Builder
  private planCard() {
    Column({ space: 10 }) {
      Row({ space: 6 }) {
        Image($r('app.media.ui_plan')).width(17).height(17).fillColor($r('app.color.accent')).accessibilityLevel('no')
        Text('AI 智能排程').fontSize(Ui.body).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
        Text('08:00–21:00').fontSize(12).fontColor($r('app.color.muted'))
        Blank()
        ActionButton({ label: '示例', hint: '查看排程示例', subdued: true, locked: this.waiting,
          onTap: (): void => this.showExample() })
      }.width('100%').alignItems(VerticalAlign.Center)
      TextArea({ text: this.sentence, placeholder: '输入新任务或偏好，如：周二下午物理作业' })
        .maxLength(400).height('auto')
        .constraintSize({ minHeight: 46, maxHeight: 92 }).fontSize(Ui.body).enabled(!this.waiting)
        .fontColor($r('app.color.ink')).placeholderColor($r('app.color.muted'))
        .backgroundColor($r('app.color.surface')).borderRadius(Ui.controlRadius)
        .border({ width: 1, color: $r('app.color.line') }).width('100%')
        .onChange((value: string): void => {
          this.sentence = value;
          this.draft = null;
          this.problem = '';
        })
      if (this.problem !== '') {
        Text(this.problem).fontSize(Ui.caption).fontColor($r('app.color.danger'))
      }
      Row({ space: 8 }) {
        if (this.waiting) {
          LoadingProgress().width(20).height(20).color($r('app.color.accent'))
          Text('正在智能排程…').fontSize(Ui.caption).fontColor($r('app.color.muted'))
          Blank()
          ActionButton({ label: '取消', onTap: (): void => this.stop() })
        } else {
          Button('本地排程', { type: ButtonType.Normal })
            .fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink'))
            .backgroundColor($r('app.color.field')).borderRadius(Ui.controlRadius)
            .constraintSize({ minHeight: Ui.touch }).layoutWeight(1)
            .enabled(!this.locked).onClick((): void => this.onLocalPlan())
          Button('AI 生成预览', { type: ButtonType.Normal })
            .fontSize(14).fontWeight(FontWeight.Bold).fontColor($r('app.color.on_accent'))
            .backgroundColor($r('app.color.accent')).borderRadius(Ui.controlRadius)
            .constraintSize({ minHeight: Ui.touch }).layoutWeight(1.5)
            .enabled(!this.locked).onClick((): void => { this.generate(); })
        }
      }.width('100%').alignItems(VerticalAlign.Center)
    }.width('100%').alignItems(HorizontalAlign.Start)
      .padding({ left: 14, right: 14, top: 8, bottom: 14 })
      .borderRadius(Ui.cardRadius).backgroundColor($r('app.color.glass_surface'))
      .border({ width: 1, color: $r('app.color.glass_border') })
      .shadow({ radius: 8, color: $r('app.color.shadow'), offsetY: 2 })
  }

  @Builder
  private reviewCard() {
    Column({ space: 10 }) {
      Row({ space: 6 }) {
        Image($r('app.media.ui_review')).width(17).height(17).fillColor($r('app.color.accent')).accessibilityLevel('no')
        Text('AI 学习复盘').fontSize(Ui.body).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink')).layoutWeight(1)
        if (!this.waiting) {
          ActionButton({ label: '示例', hint: '查看复盘示例', subdued: true, onTap: (): void => this.showExample() })
          if (this.totals === '') {
            Text('本周暂无记录').fontSize(Ui.caption).fontColor($r('app.color.muted'))
          } else if (this.reviewSummary !== null) {
            ActionButton({ label: '重新生成', hint: '重新生成 AI 复盘', locked: this.locked,
              onTap: (): void => { this.generate(); } })
          } else {
            ActionButton({ label: '生成复盘', primary: true, locked: this.locked,
              onTap: (): void => { this.generate(); } })
          }
        }
      }.width('100%').alignItems(VerticalAlign.Center)
      if (this.waiting) {
        Row({ space: 8 }) {
          LoadingProgress().width(20).height(20).color($r('app.color.accent'))
          Text('正在分析本周数据…').fontSize(Ui.caption).fontColor($r('app.color.muted'))
          Blank()
          ActionButton({ label: '取消', onTap: (): void => this.stop() })
        }.width('100%').alignItems(VerticalAlign.Center)
      }
      if (this.problem !== '') {
        Text(this.problem).fontSize(Ui.caption).fontColor($r('app.color.danger'))
      }
      if (this.totals !== '' && this.reviewSummary !== null) {
        if (this.usedTotals !== this.totals) {
          Text('本周统计已更新，可点右上角重新生成。').fontSize(12).fontColor($r('app.color.muted'))
        }
        Text(this.reviewSummary.headline)
          .fontSize(Ui.body).fontWeight(FontWeight.Bold).lineHeight(22).fontColor($r('app.color.ink'))
          .width('100%').padding({ left: 12, right: 12, top: 10, bottom: 10 })
          .backgroundColor($r('app.color.accent_soft')).borderRadius(Ui.controlRadius)
          .copyOption(CopyOptions.InApp)
        if (this.reviewSummary.tips.length > 0) {
          Column({ space: 8 }) {
            ForEach(this.reviewSummary.tips, (tip: string, index: number) => {
              Row({ space: 8 }) {
                Text(String(index + 1))
                  .fontSize(12).fontWeight(FontWeight.Bold).fontColor($r('app.color.on_accent'))
                  .textAlign(TextAlign.Center).width(20).height(20).borderRadius(10)
                  .backgroundColor($r('app.color.accent')).margin({ top: 1 })
                Text(tip).fontSize(14).lineHeight(21).fontColor($r('app.color.ink'))
                  .layoutWeight(1).copyOption(CopyOptions.InApp)
              }.width('100%').alignItems(VerticalAlign.Top)
            }, (tip: string, index: number): string => index + '/' + tip)
          }.width('100%').padding({ top: 2 })
        }
        if (this.reviewSummary.quote !== '') {
          Row({ space: 8 }) {
            Row().width(3).height(18).borderRadius(2).backgroundColor($r('app.color.success'))
            Text(this.reviewSummary.quote)
              .fontSize(13).fontWeight(FontWeight.Medium).lineHeight(20)
              .fontColor($r('app.color.success')).layoutWeight(1).copyOption(CopyOptions.InApp)
          }.width('100%').padding({ left: 10, right: 12, top: 8, bottom: 8 })
            .backgroundColor($r('app.color.scheduled_surface')).borderRadius(Ui.controlRadius)
            .alignItems(VerticalAlign.Center)
        }
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
      .padding({ left: 14, right: 14, top: 10, bottom: this.reviewSummary !== null || this.waiting || this.problem !== '' ? 14 : 10 })
      .borderRadius(Ui.cardRadius).backgroundColor($r('app.color.glass_surface'))
      .border({ width: 1, color: $r('app.color.glass_border') })
      .shadow({ radius: 8, color: $r('app.color.shadow'), offsetY: 2 })
  }

  build() {
    Column() {
      if (this.planMode) {
        this.planCard()
      } else if (this.reviewMode) {
        this.reviewCard()
      } else {
        Column({ space: this.expanded ? 8 : 0 }) {
          Row() {
            Text('AI 添加任务')
              .fontSize(Ui.body).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink')).layoutWeight(1)
            ActionButton({ label: this.expanded ? '收起' : '展开',
              showIcon: true, angle: this.expanded ? -90 : 90, icon: $r('app.media.ui_next'),
              locked: this.locked, onTap: (): void => this.toggle() })
          }.width('100%')
          if (this.expanded) {
            TextArea({ text: this.sentence, placeholder: '如明晚八点前交高数作业' })
              .maxLength(400).height('auto')
              .constraintSize({ minHeight: 44, maxHeight: 88 }).fontSize(Ui.body).enabled(!this.waiting)
              .fontColor($r('app.color.ink')).placeholderColor($r('app.color.muted'))
              .backgroundColor($r('app.color.field')).borderRadius(Ui.controlRadius).width('100%')
              .onChange((value: string): void => {
                this.sentence = value;
                this.draft = null;
                this.problem = '';
              })
            if (this.problem !== '') {
              Text(this.problem).fontSize(Ui.caption).fontColor($r('app.color.danger'))
            }
            Row({ space: 6 }) {
              if (this.waiting) {
                LoadingProgress().width(22).height(22).color($r('app.color.accent'))
                Text('生成中…').fontSize(Ui.caption).fontColor($r('app.color.muted'))
                Blank()
                ActionButton({ label: '取消', onTap: (): void => this.stop() })
              } else {
                ActionButton({ label: this.exampleTitle(), subdued: true, onTap: (): void => this.showExample() })
                Blank()
                ActionButton({ label: '识别任务',
                  primary: true, locked: this.locked || !this.sentence.trim(),
                  onTap: (): void => { this.generate(); } })
              }
            }.width('100%')
            if (this.draft !== null) {
              this.preview(this.draft)
            }
          }
        }.width('100%').alignItems(HorizontalAlign.Start)
          .padding({ left: 12, right: 12, top: 2, bottom: this.expanded ? 12 : 2 })
          .borderRadius(Ui.controlRadius).backgroundColor($r('app.color.accent_soft'))
      }
    }.width('100%')
  }
}
