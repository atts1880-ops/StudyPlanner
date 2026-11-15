import type { TimeRange } from '../model/PlannerModels';
import { parseBeijing } from './BeijingTime';

export interface RangeValidation {
  range: TimeRange | null;
  dateError: string;
  startError: string;
  endError: string;
}

export function validateRange(date: string, startText: string, endText: string): RangeValidation {
  const validDate = !Number.isNaN(parseBeijing(date, '00:00'));
  const start = parseBeijing(date, startText);
  const end = parseBeijing(date, endText);
  const result: RangeValidation = {
    range: null,
    dateError: validDate ? '' : '请输入有效日期，例如 2026-11-09。',
    startError: validDate && Number.isNaN(start) ? '请输入开始时间，例如 19:00。' : '',
    endError: validDate && Number.isNaN(end) ? '请输入结束时间，例如 20:30。' : ''
  };
  if (validDate && result.startError === '' && result.endError === '') {
    if (end <= start) {
      result.endError = '结束时间必须晚于开始时间，并且在同一天。';
    } else {
      result.range = { start: start, end: end };
    }
  }
  return result;
}

export function parseDuration(text: string): number {
  const value = text.trim();
  if (!/^\d+$/.test(value)) {
    return NaN;
  }
  const minutes = Number(value);
  return minutes >= 1 && minutes <= 1440 ? minutes : NaN;
}
