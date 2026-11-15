import { common } from '@kit.AbilityKit';
import { ChoiceButton, PlannerField } from '../components/PlannerControls';
import { PlannerRepository } from '../data/PlannerRepository';
import { currentMinute, DAY_MINUTES, formatDate, formatTime, parseBeijing,
  startOfBeijingWeek, WEEK_MINUTES } from '../logic/BeijingTime';
import { generatePlan } from '../logic/Scheduler';
import { parseDuration, validateRange } from '../logic/Validation';
import { Availability, Course, PlanResult, PlannerSnapshot, Priority, RecordKind,
  ScheduledTask, Task, UnscheduledReason, UnscheduledTask } from '../model/PlannerModels';

interface PlanView {
  plan: PlanResult;
  heading: string;
}

function emptyPlan(): PlanResult {
  return { weekStart: 0, scheduled: [], unscheduled: [] };
}

function kindLabel(kind: RecordKind): string {
  if (kind === RecordKind.Course) {
    return '课程';
  }
  return kind === RecordKind.Task ? '待办' : '可学习时段';
}

function priorityLabel(priority: Priority): string {
  if (priority === Priority.High) {
    return '高';
  }
  return priority === Priority.Low ? '低' : '中';
}

function rangeLabel(start: number, end: number): string {
  const startDate = formatDate(start);
  const endDate = formatDate(end);
  return `${startDate}  ${formatTime(start)}–${startDate === endDate ? '' : `${endDate}  `}${formatTime(end)}`;
}

@Styles function cardSurface() {
  .width('100%')
  .padding(16)
  .backgroundColor($r('app.color.surface'))
  .borderRadius(16)
  .border({ width: 1, color: $r('app.color.line') })
}

@Entry
@Component
struct Index {
  private repository: PlannerRepository | null = null;
  private inputRevision: number = 0;
  private previewRevision: number = 0;
  private scroller: Scroller = new Scroller();
  @State busy: boolean = false;
  @State ready: boolean = false;
  @State planTab: boolean = false;
  @State kind: RecordKind = RecordKind.Course;
  @State courses: Course[] = [];
  @State tasks: Task[] = [];
  @State availability: Availability[] = [];
  @State week: number = startOfBeijingWeek(currentMinute());
  @State preview: PlanResult = emptyPlan();
  @State previewReady: boolean = false;
  @State saved: PlanResult = emptyPlan();
  @State hasSaved: boolean = false;
  @State savedStale: boolean = false;
  @State notice: string = '';
  @State noticeError: boolean = false;

  @State editorOpen: boolean = false;
  @State editId: number = 0;
  @State name: string = '';
  @State location: string = '';
  @State date: string = '';
  @State startTime: string = '';
  @State endTime: string = '';
  @State duration: string = '';
  @State priority: Priority = Priority.Normal;
  @State nameError: string = '';
  @State dateError: string = '';
  @State startError: string = '';
  @State endError: string = '';
  @State durationError: string = '';

  aboutToAppear(): void {
    this.initialize();
  }

  private async initialize(): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    this.message('正在读取本地数据…');
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const repository = this.repository ?? await PlannerRepository.open(context);
      this.repository = repository;
      const snapshot = await repository.load();
      this.applySnapshot(snapshot);
      if (snapshot.plan !== null) {
        this.week = snapshot.plan.weekStart;
      }
      this.ready = true;
      this.message('');
    } catch (error) {
      this.message('无法读取本地数据，请重试。', true);
      console.error(`Planner initialization failed: ${(error as Error).message}`);
    } finally {
      this.busy = false;
    }
  }

  private applySnapshot(snapshot: PlannerSnapshot): void {
    this.courses = snapshot.courses;
    this.tasks = snapshot.tasks;
    this.availability = snapshot.availability;
    this.inputRevision = snapshot.inputRevision;
    const saved = snapshot.plan;
    this.hasSaved = saved !== null;
    this.saved = saved ?? emptyPlan();
    this.savedStale = this.hasSaved && snapshot.planRevision !== snapshot.inputRevision;
  }

  private message(text: string, error: boolean = false): void {
    this.noticeError = error;
    this.notice = text;
  }

  private clearFieldErrors(): void {
    this.nameError = '';
    this.dateError = '';
    this.startError = '';
    this.endError = '';
    this.durationError = '';
  }

  private newRecord(): void {
    this.editId = 0;
    this.name = '';
    this.location = '';
    const today = currentMinute();
    this.date = formatDate(startOfBeijingWeek(today) === this.week ? today : this.week);
    this.startTime = '';
    this.endTime = '';
    this.duration = '';
    this.priority = Priority.Normal;
    this.clearFieldErrors();
    this.editorOpen = true;
    this.message('');
    this.scroller.scrollEdge(Edge.Top);
  }

  private editCourse(item: Course): void {
    this.newRecord();
    this.editId = item.id;
    this.name = item.name;
    this.location = item.location;
    this.date = formatDate(item.start);
    this.startTime = formatTime(item.start);
    this.endTime = formatTime(item.end);
  }

  private editTask(item: Task): void {
    this.newRecord();
    this.editId = item.id;
    this.name = item.name;
    this.date = formatDate(item.deadline);
    this.endTime = formatTime(item.deadline);
    this.duration = `${item.durationMinutes}`;
    this.priority = item.priority;
  }

  private editAvailability(item: Availability): void {
    this.newRecord();
    this.editId = item.id;
    this.date = formatDate(item.start);
    this.startTime = formatTime(item.start);
    this.endTime = formatTime(item.end);
  }

  private selectKind(kind: RecordKind): void {
    if (this.kind !== kind) {
      this.editorOpen = false;
      this.kind = kind;
      this.message('');
      this.scroller.scrollEdge(Edge.Top);
    }
  }

  private async saveRecord(): Promise<void> {
    const repository = this.repository;
    if (repository === null || this.busy || !this.ready) {
      return;
    }

    this.clearFieldErrors();
    const name = this.name.trim();
    if (this.kind !== RecordKind.Availability && name === '') {
      this.nameError = this.kind === RecordKind.Course ? '请输入课程名称。' : '请输入待办名称。';
    }

    this.busy = true;
    this.message('');
    try {
      if (this.kind === RecordKind.Task) {
        const validDate = !Number.isNaN(parseBeijing(this.date, '00:00'));
        const deadline = parseBeijing(this.date, this.endTime);
        const duration = parseDuration(this.duration);
        this.dateError = validDate ? '' : '请输入有效截止日期，例如 2026-11-09。';
        this.endError = validDate && Number.isNaN(deadline) ? '请输入截止时间，例如 21:00。' : '';
        this.durationError = Number.isNaN(duration) ? '请输入 1～1440 的整数。' : '';
        if (this.nameError !== '' || Number.isNaN(deadline) || Number.isNaN(duration)) {
          return;
        }
        await repository.saveTask({ id: this.editId, name: name, deadline: deadline,
          durationMinutes: duration, priority: this.priority });
      } else {
        const checked = validateRange(this.date, this.startTime, this.endTime);
        this.dateError = checked.dateError;
        this.startError = checked.startError;
        this.endError = checked.endError;
        const range = checked.range;
        if (range === null || this.nameError !== '') {
          return;
        }
        if (this.kind === RecordKind.Course) {
          await repository.saveCourse({ id: this.editId, name: name, location: this.location.trim(),
            start: range.start, end: range.end });
        } else {
          await repository.saveAvailability({ id: this.editId, start: range.start, end: range.end });
        }
      }
      await this.refreshAfterEdit(repository, '记录已保存。');
    } catch (error) {
      this.message('记录保存失败，请重试。', true);
      console.error(`Planner record save failed: ${(error as Error).message}`);
    } finally {
      this.busy = false;
    }
  }

  private async refreshAfterEdit(repository: PlannerRepository, success: string): Promise<void> {
    const hadPreview = this.previewReady;
    this.previewReady = false;
    this.editorOpen = false;
    try {
      this.applySnapshot(await repository.load());
      this.message(hadPreview ? `${success} 原预览已失效，请重新生成计划。` : success);
    } catch (error) {
      this.ready = false;
      this.message('变更已保存，刷新数据失败。请重新加载。', true);
      console.error(`Planner refresh failed: ${(error as Error).message}`);
    }
  }

  private askDelete(kind: RecordKind, id: number, name: string): void {
    this.getUIContext().showAlertDialog({
      title: `删除${kindLabel(kind)}？`,
      message: name,
      primaryButton: { value: '取消', action: (): void => {} },
      secondaryButton: { value: '删除', action: (): void => { this.deleteRecord(kind, id); } }
    });
  }

  private async deleteRecord(kind: RecordKind, id: number): Promise<void> {
    const repository = this.repository;
    if (repository === null || this.busy || !this.ready) {
      return;
    }
    this.busy = true;
    try {
      await repository.deleteRecord(kind, id);
      await this.refreshAfterEdit(repository, '记录已删除。');
    } catch (error) {
      this.message('记录删除失败，请重试。', true);
      console.error(`Planner record delete failed: ${(error as Error).message}`);
    } finally {
      this.busy = false;
    }
  }

  private moveWeek(weeks: number): void {
    this.week += weeks * WEEK_MINUTES;
    this.previewReady = false;
    this.message('');
  }

  private makePreview(): void {
    this.preview = generatePlan(this.courses, this.tasks, this.availability, this.week, Date.now());
    this.previewRevision = this.inputRevision;
    this.previewReady = true;
    this.message('');
  }

  private async confirmPlan(): Promise<void> {
    const repository = this.repository;
    if (repository === null || this.busy || !this.ready) {
      return;
    }
    if (!this.previewReady) {
      this.message('请先生成一份新的预览。', true);
      return;
    }
    this.busy = true;
    try {
      if (await repository.savePlan(this.preview, this.previewRevision)) {
        this.saved = this.preview;
        this.hasSaved = true;
        this.savedStale = false;
        this.previewReady = false;
        this.message('学习计划已保存。');
      } else {
        await this.refreshAfterEdit(repository, '录入数据已更新。');
      }
    } catch (error) {
      this.message('计划保存失败，请重试。', true);
      console.error(`Planner plan save failed: ${(error as Error).message}`);
    } finally {
      this.busy = false;
    }
  }

  @Builder
  private header() {
    Column({ space: 6 }) {
      Text('学程  /  学习规划').fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.header_hint'))
      Text(this.planTab ? '周计划' : '安排准备')
        .fontSize(30).fontWeight(FontWeight.Bold).fontColor($r('app.color.header_ink'))
      Text(this.planTab ? '在截止前，为任务找到连续空档。' : '先录入课程、待办和可学习时间。')
        .fontSize(14).fontColor($r('app.color.header_hint'))
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
    .padding({ top: 20, bottom: 20, left: 20, right: 20 })
    .backgroundColor($r('app.color.header'))
  }

  @Builder
  private navigation() {
    Row({ space: 8 }) {
      Column() {
        ChoiceButton({ label: '数据录入', selected: !this.planTab, locked: this.busy,
          onTap: (): void => { this.planTab = false; this.scroller.scrollEdge(Edge.Top); } })
      }.layoutWeight(1)
      Column() {
        ChoiceButton({ label: '周计划', selected: this.planTab, locked: this.busy,
          onTap: (): void => { this.planTab = true; this.scroller.scrollEdge(Edge.Top); } })
      }.layoutWeight(1)
    }.width('100%').padding(12).backgroundColor($r('app.color.surface'))
  }

  @Builder
  private inputPage() {
    Column({ space: 12 }) {
      Row({ space: 8 }) {
        Column() {
          ChoiceButton({ label: '课程', selected: this.kind === RecordKind.Course, locked: this.busy,
            onTap: (): void => this.selectKind(RecordKind.Course) })
        }.layoutWeight(1)
        Column() {
          ChoiceButton({ label: '待办', selected: this.kind === RecordKind.Task, locked: this.busy,
            onTap: (): void => this.selectKind(RecordKind.Task) })
        }.layoutWeight(1)
        Column() {
          ChoiceButton({ label: '可学习时间', selected: this.kind === RecordKind.Availability, locked: this.busy,
            onTap: (): void => this.selectKind(RecordKind.Availability) })
        }.layoutWeight(1)
      }.width('100%')

      if (this.editorOpen) {
        this.editor()
      } else {
        ChoiceButton({ label: `新增${kindLabel(this.kind)}`, selected: true, locked: this.busy,
          onTap: (): void => this.newRecord() })
      }

      if (this.kind === RecordKind.Course) {
        if (this.courses.length === 0) {
          this.empty('还没有课程', '按课表中的实际日期录入上课时间。')
        }
        ForEach(this.courses, (item: Course) => {
          this.recordCard(item.name, `${rangeLabel(item.start, item.end)}${item.location === '' ? '' : `\n${item.location}`}`,
            (): void => this.editCourse(item), (): void => this.askDelete(RecordKind.Course, item.id, item.name))
        }, (item: Course): string => `${item.id}/${item.name}/${item.start}/${item.end}/${item.location}`)
      } else if (this.kind === RecordKind.Task) {
        if (this.tasks.length === 0) {
          this.empty('还没有待办', '为学习任务填写截止时间和预计耗时。')
        }
        ForEach(this.tasks, (item: Task) => {
          this.recordCard(item.name, `${formatDate(item.deadline)}  ${formatTime(item.deadline)} 截止\n` +
            `${item.durationMinutes} 分钟 · ${priorityLabel(item.priority)}优先级`,
            (): void => this.editTask(item), (): void => this.askDelete(RecordKind.Task, item.id, item.name))
        }, (item: Task): string => `${item.id}/${item.name}/${item.deadline}/${item.durationMinutes}/${item.priority}`)
      } else {
        if (this.availability.length === 0) {
          this.empty('还没有可学习时间', '可以在同一天录入多个时间段。')
        }
        ForEach(this.availability, (item: Availability) => {
          this.recordCard('可学习时段', rangeLabel(item.start, item.end),
            (): void => this.editAvailability(item),
            (): void => this.askDelete(RecordKind.Availability, item.id, rangeLabel(item.start, item.end)))
        }, (item: Availability): string => `${item.id}/${item.start}/${item.end}`)
      }
    }.width('100%')
  }

  @Builder
  private editor() {
    Column({ space: 12 }) {
      Text(`${this.editId === 0 ? '新增' : '编辑'}${kindLabel(this.kind)}`)
        .fontSize(19).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
      if (this.kind !== RecordKind.Availability) {
        PlannerField({ label: this.kind === RecordKind.Course ? '课程名称' : '待办名称', value: this.name,
          hint: this.kind === RecordKind.Course ? '例如 软件工程' : '例如 高数作业', error: this.nameError,
          locked: this.busy, onValueChange: (value: string): void => { this.name = value; this.nameError = ''; } })
      }
      PlannerField({ label: this.kind === RecordKind.Task ? '截止日期' : '日期', value: this.date,
        hint: 'YYYY-MM-DD', error: this.dateError, locked: this.busy,
        onValueChange: (value: string): void => { this.date = value; this.dateError = ''; } })
      if (this.kind !== RecordKind.Task) {
        PlannerField({ label: '开始时间', value: this.startTime, hint: 'HH:mm，例如 19:00', error: this.startError,
          locked: this.busy, onValueChange: (value: string): void => { this.startTime = value; this.startError = ''; } })
      }
      PlannerField({ label: this.kind === RecordKind.Task ? '截止时间' : '结束时间', value: this.endTime,
        hint: 'HH:mm，例如 21:00', error: this.endError, locked: this.busy,
        onValueChange: (value: string): void => { this.endTime = value; this.endError = ''; } })
      if (this.kind === RecordKind.Course) {
        PlannerField({ label: '地点（选填）', value: this.location, hint: '例如 301 教室', locked: this.busy,
          onValueChange: (value: string): void => { this.location = value; } })
      }
      if (this.kind === RecordKind.Task) {
        PlannerField({ label: '预计耗时（分钟）', value: this.duration, hint: '例如 60', error: this.durationError,
          locked: this.busy, numeric: true,
          onValueChange: (value: string): void => { this.duration = value; this.durationError = ''; } })
        Text('优先级').fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink'))
        Row({ space: 8 }) {
          Column() {
            ChoiceButton({ label: '低', selected: this.priority === Priority.Low, locked: this.busy,
              onTap: (): void => { this.priority = Priority.Low; } })
          }.layoutWeight(1)
          Column() {
            ChoiceButton({ label: '中', selected: this.priority === Priority.Normal, locked: this.busy,
              onTap: (): void => { this.priority = Priority.Normal; } })
          }.layoutWeight(1)
          Column() {
            ChoiceButton({ label: '高', selected: this.priority === Priority.High, locked: this.busy,
              onTap: (): void => { this.priority = Priority.High; } })
          }.layoutWeight(1)
        }.width('100%')
      }
      Row({ space: 8 }) {
        Column() {
          ChoiceButton({ label: '取消', locked: this.busy, onTap: (): void => { this.editorOpen = false; } })
        }.layoutWeight(1)
        Column() {
          ChoiceButton({ label: this.busy ? '正在保存…' : '保存记录', selected: true, locked: this.busy,
            onTap: (): void => { this.saveRecord(); } })
        }.layoutWeight(2)
      }.width('100%')
    }.alignItems(HorizontalAlign.Start).cardSurface()
  }

  @Builder
  private recordCard(name: string, detail: string, edit: () => void, remove: () => void) {
    Column({ space: 8 }) {
      Text(name).fontSize(17).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
      Text(detail).fontSize(14).fontColor($r('app.color.muted'))
      Row({ space: 8 }) {
        Button('编辑', { type: ButtonType.Normal })
          .constraintSize({ minHeight: 48, minWidth: 64 })
          .backgroundColor($r('app.color.field')).fontColor($r('app.color.ink')).borderRadius(10)
          .enabled(!this.busy).onClick(edit)
        Button('删除', { type: ButtonType.Normal })
          .constraintSize({ minHeight: 48, minWidth: 64 })
          .backgroundColor($r('app.color.warning_surface')).fontColor($r('app.color.danger')).borderRadius(10)
          .enabled(!this.busy).onClick(remove)
      }.justifyContent(FlexAlign.End).width('100%')
    }.alignItems(HorizontalAlign.Start).cardSurface()
  }

  @Builder
  private empty(title: string, hint: string) {
    Column({ space: 6 }) {
      Text(title).fontSize(17).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink'))
      Text(hint).fontSize(14).fontColor($r('app.color.muted'))
    }.alignItems(HorizontalAlign.Start).cardSurface()
  }

  @Builder
  private planPage() {
    Column({ space: 12 }) {
      Column({ space: 10 }) {
        Text('规划周 · 北京时间').fontSize(14).fontColor($r('app.color.muted'))
        Text(`${formatDate(this.week)}  至  ${formatDate(this.week + 6 * DAY_MINUTES)}`)
          .fontSize(17).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
        Row({ space: 8 }) {
          Column() {
            ChoiceButton({ label: '上一周', locked: this.busy, onTap: (): void => this.moveWeek(-1) })
          }.layoutWeight(1)
          Column() {
            ChoiceButton({ label: '下一周', locked: this.busy, onTap: (): void => this.moveWeek(1) })
          }.layoutWeight(1)
        }.width('100%')
        ChoiceButton({ label: '生成预览', selected: !this.previewReady, locked: this.busy,
          onTap: (): void => this.makePreview() })
      }.alignItems(HorizontalAlign.Start).cardSurface()

      if (this.previewReady) {
        this.planResults({ plan: this.preview, heading: '计划预览 · 未保存' })
        ChoiceButton({ label: this.busy ? '正在保存…' : '确认保存', selected: true, locked: this.busy,
          onTap: (): void => { this.confirmPlan(); } })
      } else if (this.hasSaved && this.saved.weekStart === this.week) {
        this.planResults({ plan: this.saved, heading: this.savedStale ? '已保存计划 · 待更新' : '已保存计划' })
        if (this.savedStale) {
          Text('录入数据已变更，请重新生成预览。').fontSize(14).fontColor($r('app.color.danger'))
        }
      } else {
        this.empty('本周还没有计划', '录入待办与可学习时间后，点击「生成预览」。')
      }
    }.width('100%')
  }

  @Builder
  private planResults($$: PlanView) {
    Column({ space: 10 }) {
      Text($$.heading).fontSize(18).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
      Text(`已安排 ${$$.plan.scheduled.length} 项`).fontSize(15).fontColor($r('app.color.accent'))
      if ($$.plan.scheduled.length === 0) {
        Text('本周没有已安排任务。').fontSize(14).fontColor($r('app.color.muted'))
      }
      ForEach($$.plan.scheduled, (item: ScheduledTask) => {
        Column({ space: 4 }) {
          Text(item.name).fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink'))
          Text(`${rangeLabel(item.start, item.end)} · ${item.durationMinutes} 分钟`)
            .fontSize(14).fontColor($r('app.color.muted'))
        }.width('100%').padding(12).alignItems(HorizontalAlign.Start)
        .backgroundColor($r('app.color.scheduled_surface')).borderRadius(10)
      }, (item: ScheduledTask): string => `${item.taskId}/${item.name}/${item.start}/${item.end}`)
      Text(`未安排 ${$$.plan.unscheduled.length} 项`).fontSize(15).fontColor($r('app.color.danger'))
      if ($$.plan.unscheduled.length === 0) {
        Text('没有待处理的排程问题。').fontSize(14).fontColor($r('app.color.muted'))
      }
      ForEach($$.plan.unscheduled, (item: UnscheduledTask) => {
        Column({ space: 4 }) {
          Text(`${item.name} · ${item.durationMinutes} 分钟`)
            .fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink'))
          Text(item.reason === UnscheduledReason.Overdue ? '已过期' : '本周截止前无足够的连续空闲时间')
            .fontSize(14).fontColor($r('app.color.danger'))
        }.width('100%').padding(12).alignItems(HorizontalAlign.Start)
        .backgroundColor($r('app.color.warning_surface')).borderRadius(10)
      }, (item: UnscheduledTask): string => `${item.taskId}/${item.name}/${item.durationMinutes}/${item.reason}`)
    }.alignItems(HorizontalAlign.Start).cardSurface()
  }

  build() {
    Column() {
      this.header()
      Scroll(this.scroller) {
        Column({ space: 12 }) {
          if (this.notice !== '') {
            Text(this.notice).fontSize(14)
              .fontColor(this.noticeError ? $r('app.color.danger') : $r('app.color.ink'))
              .width('100%').padding(12).borderRadius(10)
              .backgroundColor(this.noticeError ? $r('app.color.warning_surface') : $r('app.color.scheduled_surface'))
          }
          if (!this.ready) {
            if (!this.busy) {
              ChoiceButton({ label: '重新加载', selected: true, onTap: (): void => { this.initialize(); } })
            }
          } else if (this.planTab) {
            this.planPage()
          } else {
            this.inputPage()
          }
        }.width('100%').constraintSize({ maxWidth: 680 }).padding(16)
      }.width('100%').layoutWeight(1).align(Alignment.Top)
      this.navigation()
    }.height('100%').width('100%').backgroundColor($r('app.color.canvas'))
  }
}
