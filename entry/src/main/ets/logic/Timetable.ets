import { availableHours } from './FreeTime';
import type { Course, ScheduledTask, TimeRange } from '../model/PlannerModels';
import { DAY_MINUTES } from './BeijingTime';

export interface SchoolPeriod {
  label: string;
  start: number;
  end: number;
}

export const SCHOOL_PERIODS: SchoolPeriod[] = [
  { label: '第1～2节 · 08:00–09:45', start: 480, end: 585 },
  { label: '第3～4节 · 10:15–12:00', start: 615, end: 720 },
  { label: '午一 · 12:10–13:00', start: 730, end: 780 },
  { label: '午二 · 13:10–14:00', start: 790, end: 840 },
  { label: '第5～6节 · 14:00–15:45', start: 840, end: 945 },
  { label: '第7～8节 · 16:15–18:00', start: 975, end: 1080 },
  { label: '第9～10节 · 18:45–20:30', start: 1125, end: 1230 },
  { label: '第11节 · 20:35–21:25', start: 1235, end: 1285 }
];

export const COURSE_COLOR_NAMES: string[] = ['蓝色', '青绿', '金色', '珊瑚', '紫色', '湖蓝', '粉色', '草绿'];

export interface CourseGroup {
  name: string;
  courses: Course[];
}

/** Group the selected week's list only; keep every occurrence for editing and scheduling. */
export function groupCoursesByName(courses: Course[]): CourseGroup[] {
  const ordered = courses.slice().sort((a: Course, b: Course): number =>
    a.start - b.start || a.end - b.end || a.id - b.id);
  const groups: CourseGroup[] = [];
  const byName = new Map<string, CourseGroup>();
  for (const course of ordered) {
    const name = course.name.trim();
    let group = byName.get(name);
    if (group === undefined) {
      group = { name: name, courses: [] };
      byName.set(name, group);
      groups.push(group);
    }
    group.courses.push(course);
  }
  return groups;
}

export interface GridPlacement extends TimeRange {
  lane: number;
  laneCount: number;
}

export interface CoursePlacement extends GridPlacement {
  course: Course;
}

export interface StudyPlacement extends GridPlacement {
  task: ScheduledTask;
}

export interface TimetableDay {
  study: StudyPlacement[];
  freeHours: number[];
  date: number;
  items: CoursePlacement[];
}

export interface TimetableData {
  startHour: number;
  endHour: number;
  days: TimetableDay[];
}

export function courseSlot(day: number, minuteOfDay: number): TimeRange {
  const period = SCHOOL_PERIODS.find((p: SchoolPeriod): boolean => minuteOfDay >= p.start && minuteOfDay < p.end);
  if (period !== undefined) {
    return { start: day + period.start, end: day + period.end };
  }
  const start = Math.max(0, Math.min(1410, Math.floor(minuteOfDay / 30) * 30));
  return { start: day + start, end: day + start + 30 };
}

export function timetableData(courses: Course[], weekStart: number, scheduled: ScheduledTask[] = [],
  nowMs: number = Date.now()): TimetableData {
  const result: TimetableData = { startHour: 8, endHour: 22, days: [] };
  for (let dayIndex = 0; dayIndex < 7; dayIndex++) {
    const date = weekStart + dayIndex * DAY_MINUTES;
    const items: CoursePlacement[] = courses.filter((c: Course): boolean => c.start < date + DAY_MINUTES && c.end > date)
      .map((c: Course): CoursePlacement => ({
        course: c, start: Math.max(c.start, date), end: Math.min(c.end, date + DAY_MINUTES), lane: 0, laneCount: 1
      }));
    items.sort((a: CoursePlacement, b: CoursePlacement): number =>
      a.start - b.start || a.end - b.end || a.course.id - b.course.id);
    const study = scheduled.filter((t: ScheduledTask): boolean => t.start < date + DAY_MINUTES && t.end > date)
      .map((t: ScheduledTask): StudyPlacement => ({
        task: t, start: Math.max(t.start, date), end: Math.min(t.end, date + DAY_MINUTES), lane: 0, laneCount: 1
      })).sort((a: StudyPlacement, b: StudyPlacement): number => a.start - b.start || a.end - b.end);
    // Share lanes so a new course cannot cover a previously saved study appointment.
    const blocks: GridPlacement[] = [];
    for (const item of items) { blocks.push(item); }
    for (const slot of study) { blocks.push(slot); }
    blocks.sort((a: GridPlacement, b: GridPlacement): number => a.start - b.start || a.end - b.end);
    const freeHours = availableHours(date, blocks, nowMs).map((slot: TimeRange): number => (slot.start - date) / 60);
    let group: GridPlacement[] = [];
    let groupEnd = 0;
    let laneEnds: number[] = [];
    for (const item of blocks) {
      if (item.start >= groupEnd) {
        for (const previous of group) {
          previous.laneCount = laneEnds.length;
        }
        group = [];
        laneEnds = [];
      }
      let lane = laneEnds.findIndex((end: number): boolean => end <= item.start);
      if (lane < 0) {
        lane = laneEnds.length;
      }
      laneEnds[lane] = item.end;
      item.lane = lane;
      group.push(item);
      groupEnd = Math.max(groupEnd, item.end);
      result.startHour = Math.min(result.startHour, Math.floor((item.start - date) / 60));
      result.endHour = Math.max(result.endHour, Math.ceil((item.end - date) / 60));
    }
    for (const previous of group) {
      previous.laneCount = laneEnds.length;
    }
    result.days.push({ date: date, items: items, study: study, freeHours: freeHours });
  }
  return result;
}
