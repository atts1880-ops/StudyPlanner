import { asset } from '@kit.AssetStoreKit';
import { util } from '@kit.ArkTS';
import type { BusinessError } from '@kit.BasicServicesKit';

function keySelector(): asset.AssetMap {
  const selector: asset.AssetMap = new Map();
  selector.set(asset.Tag.ALIAS, new util.TextEncoder().encodeInto('studyplanner.qwen.beijing.v1'));
  return selector;
}

export function validQwenKey(key: string): boolean {
  return key.length <= 1024 && /^sk-[A-Za-z0-9_-]+(\.[A-Za-z0-9_-]+)*$/.test(key);
}

async function queryKey(mode: asset.ReturnType): Promise<asset.AssetMap[]> {
  const selector = keySelector();
  selector.set(asset.Tag.RETURN_TYPE, mode);
  try {
    return await asset.query(selector);
  } catch (error) {
    if ((error as BusinessError).code === asset.ErrorCode.NOT_FOUND) {
      return [];
    }
    throw new Error('无法读取本机密钥，请解锁设备后重试。');
  }
}

export async function hasQwenKey(): Promise<boolean> {
  return (await queryKey(asset.ReturnType.ATTRIBUTES)).length > 0;
}

interface KeyList {
  keys: string[];
  selected: number;
}

export interface KeyRow {
  index: number;
  label: string;
  selected: boolean;
}

export function maskQwenKey(key: string): string {
  if (key.length <= 7) {
    return '••••';
  }
  return (key.length >= 15 ? key.slice(0, 6) : 'sk-') + '••••' + key.slice(-4);
}

async function loadList(): Promise<KeyList> {
  const records = await queryKey(asset.ReturnType.ALL);
  if (records.length === 0) {
    return { keys: [], selected: -1 };
  }
  const bytes = records[0].get(asset.Tag.SECRET);
  if (!(bytes instanceof Uint8Array)) {
    throw new Error('无法读取密钥。');
  }
  try {
    const value = util.TextDecoder.create('utf-8').decodeToString(bytes);
    // Older versions stored a single key under this alias.
    if (validQwenKey(value)) {
      return { keys: [value], selected: 0 };
    }
    const list = JSON.parse(value) as KeyList;
    if (Array.isArray(list.keys) && Number.isInteger(list.selected) && list.selected >= 0 &&
      list.selected < list.keys.length && list.keys.every((item: string): boolean => validQwenKey(item))) {
      return list;
    }
  } catch {
    throw new Error('密钥列表读取失败。');
  } finally {
    bytes.fill(0);
  }
  throw new Error('密钥列表格式异常。');
}

export async function listQwenKeys(): Promise<KeyRow[]> {
  const list = await loadList();
  return list.keys.map((key: string, index: number): KeyRow => {
    return { index: index, label: maskQwenKey(key), selected: index === list.selected };
  });
}

export async function readQwenKey(): Promise<string> {
  const list = await loadList();
  if (list.selected < 0) {
    throw new Error('请先在右上角的「AI 配置」中保存密钥。');
  }
  return list.keys[list.selected];
}

export async function saveQwenKey(value: string): Promise<void> {
  const key = value.trim();
  if (!validQwenKey(key)) {
    throw new Error('请粘贴完整的百炼 API Key（以 sk- 开头）。');
  }
  const list = await loadList();
  const index = list.keys.indexOf(key);
  list.selected = index >= 0 ? index : list.keys.push(key) - 1;
  await storeList(list);
}

async function checkedList(row: KeyRow): Promise<KeyList> {
  const list = await loadList();
  if (!list.keys[row.index] || maskQwenKey(list.keys[row.index]) !== row.label ||
    (list.selected === row.index) !== row.selected) {
    throw new Error('密钥列表已更新，请重新打开配置。');
  }
  return list;
}

export async function selectQwenKey(row: KeyRow): Promise<void> {
  const list = await checkedList(row);
  list.selected = row.index;
  await storeList(list);
}

export async function deleteQwenKey(row: KeyRow): Promise<void> {
  const list = await checkedList(row);
  list.keys.splice(row.index, 1);
  if (list.keys.length === 0) {
    await clearQwenKey();
    return;
  }
  if (list.selected === row.index) {
    list.selected = 0;
  } else if (list.selected > row.index) {
    list.selected--;
  }
  await storeList(list);
}

async function storeList(list: KeyList): Promise<void> {
  const key = list.keys.length === 1 ? list.keys[0] : JSON.stringify(list);
  const data = keySelector();
  const bytes = new util.TextEncoder().encodeInto(key);
  data.set(asset.Tag.SECRET, bytes);
  data.set(asset.Tag.ACCESSIBILITY, asset.Accessibility.DEVICE_UNLOCKED);
  data.set(asset.Tag.SYNC_TYPE, asset.SyncType.NEVER);
  data.set(asset.Tag.CONFLICT_RESOLUTION, asset.ConflictResolution.OVERWRITE);
  try {
    await asset.add(data);
  } catch {
    throw new Error('密钥未保存，请检查设备的安全存储后重试。');
  } finally {
    bytes.fill(0);
  }
}

async function clearQwenKey(): Promise<void> {
  try {
    await asset.remove(keySelector());
  } catch (error) {
    if ((error as BusinessError).code !== asset.ErrorCode.NOT_FOUND) {
      throw new Error('清除失败，请解锁设备后重试。');
    }
  }
}
