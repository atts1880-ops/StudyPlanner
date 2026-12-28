import { ActionButton, Ui } from './PlannerControls';
import { deleteQwenKey, KeyRow, listQwenKeys, saveQwenKey, selectQwenKey } from '../data/QwenKeyStore';
import { QwenRequest } from '../data/QwenService';

enum KeyAction { Read = '读取', Save = '保存', Verify = '验证', Select = '切换', Delete = '删除' }

@Component
export struct QwenSettings {
  @State private input: string = '';
  @State private rows: KeyRow[] = [];
  @State private pending: string = '正在读取配置…';
  @State private feedback: string = '';
  @State private failed: boolean = false;
  private request: QwenRequest = new QwenRequest();
  private active: boolean = false;

  aboutToAppear(): void {
    this.active = true;
    this.run(KeyAction.Read);
  }

  aboutToDisappear(): void {
    this.active = false;
    this.request.cancel();
    this.input = '';
  }

  private async run(action: KeyAction, row?: KeyRow): Promise<void> {
    if (action !== KeyAction.Read && this.pending !== '') {
      return;
    }
    const key = this.input.trim();
    this.pending = '正在' + action + '…';
    this.feedback = '';
    this.failed = false;
    let message = '';
    try {
      if (action === KeyAction.Verify) {
        await this.request.verify(key);
        message = key ? '连接成功，点击保存后生效。' : '当前密钥连接成功。';
      } else {
        if (action === KeyAction.Save) {
          await saveQwenKey(key);
          this.input = '';
        } else if (action === KeyAction.Select && row) {
          await selectQwenKey(row);
        } else if (action === KeyAction.Delete && row) {
          await deleteQwenKey(row);
        }
        const rows = await listQwenKeys();
        if (this.active) {
          this.rows = rows;
        }
      }
      if (this.active) {
        this.feedback = message;
      }
    } catch (error) {
      if (this.active) {
        this.failed = true;
        this.feedback = (error as Error).message || '操作失败，请重试。';
      }
    } finally {
      if (this.active) {
        this.pending = '';
      }
    }
  }

  private confirmDelete(row: KeyRow): void {
    const next = this.rows.find((item: KeyRow): boolean => item.index !== row.index);
    this.getUIContext().showAlertDialog({
      title: '删除 ' + row.label + '？',
      message: !row.selected ? '当前使用的密钥不变。' :
        (next ? '删除后将使用 ' + next.label + '。' : '删除后需重新添加密钥才能使用 AI。'),
      primaryButton: { value: '取消', action: (): void => {} },
      secondaryButton: { value: '删除', fontColor: $r('app.color.danger'),
        action: (): void => { this.run(KeyAction.Delete, row); } }
    });
  }

  @Builder
  keyTable() {
    Column() {
      Row() {
        Text('API Key').fontSize(Ui.caption).fontColor($r('app.color.muted')).layoutWeight(1)
        Text('状态').fontSize(Ui.caption).fontColor($r('app.color.muted')).width(76).textAlign(TextAlign.Center)
        Text('操作').fontSize(Ui.caption).fontColor($r('app.color.muted')).width(Ui.touch).textAlign(TextAlign.Center)
      }.width('100%').height(36).backgroundColor($r('app.color.field')).borderRadius(10)
        .padding({ left: 10, right: 4 })
      ForEach(this.rows, (item: KeyRow) => {
        Row() {
          Text(item.label).fontSize(14).fontColor($r('app.color.ink')).layoutWeight(1)
          Column() {
            if (item.selected) {
              Text('使用中').fontSize(Ui.caption).fontColor($r('app.color.success'))
                .padding({ left: 9, right: 9, top: 4, bottom: 4 }).borderRadius(12)
                .backgroundColor($r('app.color.scheduled_surface'))
            } else {
              ActionButton({ label: '使用', locked: !!this.pending, hint: '使用 ' + item.label,
                onTap: (): void => { this.run(KeyAction.Select, item); } })
            }
          }.width(76)
          ActionButton({ label: '', icon: $r('app.media.ui_delete'), hint: '删除 ' + item.label,
            danger: true, locked: !!this.pending, onTap: (): void => this.confirmDelete(item) })
        }.width('100%').padding({ left: 10, right: 4, top: 3, bottom: 3 })
        if (item.index < this.rows.length - 1) {
          Divider().color($r('app.color.line'))
        }
      }, (item: KeyRow): string => item.index + '-' + item.label + '-' + item.selected)
    }.width('100%')
  }

  build() {
    Column({ space: Ui.gap }) {
      Row({ space: 8 }) {
        Image($r('app.media.ui_lock')).width(19).height(19).fillColor($r('app.color.accent')).accessibilityLevel('no')
        Text('通义千问 API Key').fontSize(Ui.title).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink')).layoutWeight(1)
      }.width('100%')
      TextInput({ text: this.input, placeholder: this.rows.length > 0 ? '添加新的 API Key' : '请填写 API Key' })
        .type(InputType.Password).enableAutoFill(false).enabled(!this.pending).accessibilityText('千问 API Key')
        .fontColor($r('app.color.ink')).placeholderColor($r('app.color.muted'))
        .backgroundColor($r('app.color.field')).borderRadius(Ui.controlRadius).height(48).width('100%')
        .onChange((value: string): void => { this.input = value; this.feedback = ''; })
      if (this.pending || this.feedback) {
        Text(this.pending || this.feedback).fontSize(14)
          .fontColor(this.failed ? $r('app.color.danger') : $r('app.color.accent'))
      } else if (this.rows.length === 0) {
        Text('保存一次，以后无需重复填写。').fontSize(Ui.caption).fontColor($r('app.color.muted'))
      }
      Row({ space: 4 }) {
        Blank()
        ActionButton({ label: '验证连接', locked: !!this.pending || (this.rows.length === 0 && !this.input.trim()),
          onTap: (): void => { this.run(KeyAction.Verify); } })
        ActionButton({ label: '保存', primary: true, locked: !!this.pending || !this.input.trim(),
          onTap: (): void => { this.run(KeyAction.Save); } })
      }.width('100%')
      if (this.rows.length > 0) {
        this.keyTable()
      }
    }.width('100%').alignItems(HorizontalAlign.Start).padding(Ui.pad)
      .backgroundColor($r('app.color.glass_surface')).borderRadius(Ui.cardRadius)
      .border({ width: 1, color: $r('app.color.glass_border') })
  }
}
