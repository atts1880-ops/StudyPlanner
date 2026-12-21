import type { Task } from '../model/PlannerModels';
import { formatDate, MINUTE_MS } from '../logic/BeijingTime';
import { countdownDays } from '../logic/TaskCountdown';

const COLOR_NAMES: string[] = ['蓝色', '青绿', '金色', '珊瑚', '紫色', '湖蓝', '粉色', '草绿'];

export function taskAccent(index: number = 0): Resource {
  const colors: Resource[] = [$r('app.color.task_accent_0'), $r('app.color.task_accent_1'),
    $r('app.color.task_accent_2'), $r('app.color.task_accent_3'), $r('app.color.task_accent_4'),
    $r('app.color.task_accent_5'), $r('app.color.task_accent_6'), $r('app.color.task_accent_7')];
  return colors[index] ?? colors[0];
}

@Component
export struct TaskColorPicker {
  @Prop selected: number = 0;
  @Prop busy: boolean = false;
  onChoose: (index: number) => void = (_index: number): void => {};

  build() {
    Flex({ wrap: FlexWrap.Wrap }) {
      ForEach(COLOR_NAMES, (name: string, index: number) => {
        Button({ type: ButtonType.Circle }) {
          Text(this.selected === index ? '✓' : '').fontSize(18).fontColor(Color.White)
        }.width(44).height(44).padding(0).margin({ right: 4, bottom: 6 })
          .backgroundColor(taskAccent(index))
          .border({ width: this.selected === index ? 3 : 1,
            color: this.selected === index ? $r('app.color.ink') : $r('app.color.line') })
          .accessibilityText(name + (this.selected === index ? '，已选择' : ''))
          .enabled(!this.busy).onClick((): void => this.onChoose(index))
      }, (name: string): string => name)
    }.width('100%')
  }
}

@Component
export struct TaskCountdownGrid {
  @Prop tasks: Task[] = [];
  @Prop nowMs: number = 0;
  @Prop busy: boolean = false;
  onOpen: (id: number) => void = (_id: number): void => {};
  @State private availableWidth: number = 320;

  private columns(): number {
    return this.availableWidth < 300 ? 1 : this.availableWidth >= 720 ? 3 : 2;
  }

  private description(task: Task): string {
    if (task.completedAt != null) {
      return '完成于 ' + formatDate(Math.floor(task.completedAt / MINUTE_MS));
    }
    const days = countdownDays(task.deadline, this.nowMs);
    return days > 0 ? '还有 ' + days + ' 天' : days < 0 ? '已过 ' + Math.abs(days) + ' 天' : '今天到期';
  }

  private countdownKey(task: Task, index: number): string {
    const day = task.completedAt != null ? 'done' : String(countdownDays(task.deadline, this.nowMs));
    return index + '/' + this.columns() + '/' + day + '/' + task.id + '/' + task.name + '/' +
      task.deadline + '/' + task.completedAt + '/' + task.colorIndex;
  }

  @Builder
  private card(task: Task) {
    Button({ type: ButtonType.Normal }) {
      Column({ space: 8 }) {
        Text(task.name).fontSize(16).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
          .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).constraintSize({ minHeight: 40 })
        if (task.completedAt != null) {
          Text('已完成').fontSize(25).fontWeight(FontWeight.Bold).fontColor(taskAccent(task.colorIndex))
        } else {
          Row({ space: 5 }) {
            Text(String(Math.abs(countdownDays(task.deadline, this.nowMs)))).fontSize(38)
              .fontWeight(FontWeight.Bold).fontColor(taskAccent(task.colorIndex))
            Text('天').fontSize(15).fontWeight(FontWeight.Medium).fontColor(taskAccent(task.colorIndex))
              .margin({ bottom: 5 })
          }.alignItems(VerticalAlign.Bottom)
        }
        Text(this.description(task)).fontSize(12).fontColor($r('app.color.muted'))
        Text(formatDate(task.deadline)).fontSize(12).fontColor($r('app.color.muted'))
      }.width('100%').padding({ left: 14, right: 12, top: 14, bottom: 14 }).alignItems(HorizontalAlign.Start)
    }.width('100%').padding(0).constraintSize({ minHeight: 174 }).borderRadius(20)
      .backgroundColor($r('app.color.glass_surface')).backdropBlur(18)
      .border({ width: { left: 4, top: 1.2, right: 1.2, bottom: 1.2 },
        color: { left: taskAccent(task.colorIndex), top: $r('app.color.glass_border'),
          right: $r('app.color.glass_border'), bottom: $r('app.color.glass_border') } })
      .shadow({ radius: 14, color: '#14103B62', offsetX: 0, offsetY: 5 })
      .accessibilityText(task.name + '，' + this.description(task) + '，' + formatDate(task.deadline) + '，点击查看任务')
      .enabled(!this.busy).onClick((): void => this.onOpen(task.id))
  }

  build() {
    Flex({ wrap: FlexWrap.Wrap, alignItems: ItemAlign.Start }) {
      ForEach(this.tasks, (task: Task, index: number) => {
        Column() { this.card(task) }
          .width((this.availableWidth - (this.columns() - 1) * 12) / this.columns())
          .margin({ right: index % this.columns() === this.columns() - 1 ? 0 : 12, bottom: 12 })
      }, (task: Task, index: number): string => this.countdownKey(task, index))
    }.width('100%').onAreaChange((_old: Area, area: Area): void => {
      const width = Number(area.width);
      if (width > 0 && Math.abs(width - this.availableWidth) >= 1) {
        this.availableWidth = width;
      }
    })
  }
}
