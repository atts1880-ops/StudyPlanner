import type { Course } from '../model/PlannerModels';
import { DAY_MINUTES, WEEK_MINUTES, parseBeijing } from '../logic/BeijingTime';

// 9月1日为用户提供的第一周开课日，该周周一为8月31日。
export const SEMESTER_WEEK_START: number = parseBeijing('2026-08-31', '00:00');
export const SEMESTER_WEEK_COUNT: number = 19;
export const SEMESTER_COURSE_SET: string = 'personal-timetable-2026-autumn-v1';

export interface SemesterCourseRule {
  name: string;
  teacher: string;
  location: string;
  day: number;
  weeks: number[];
  start: number;
  end: number;
  colorIndex: number;
  periods: string;
}

function weeks(first: number, last: number): number[] {
  const result: number[] = [];
  for (let week = first; week <= last; week++) {
    result.push(week);
  }
  return result;
}

export const SEMESTER_COURSE_RULES: SemesterCourseRule[] = [
  { name: '计算机病毒与防治技术', teacher: '张睿', location: 'D3414（将军路）',
    day: 0, weeks: weeks(7, 16), start: 480, end: 585, colorIndex: 0, periods: '第1～2节' },
  { name: '密码学', teacher: '袁家斌、许娟、薛乔', location: '10303（将军路）',
    day: 0, weeks: weeks(1, 12), start: 615, end: 720, colorIndex: 4, periods: '第3～4节' },
  { name: '软件工程原理与应用 I', teacher: '张静宣', location: 'D3316（将军路）',
    day: 0, weeks: weeks(1, 12), start: 840, end: 945, colorIndex: 2, periods: '第5～6节' },
  { name: '形势与政策（3）', teacher: '杨一', location: '2111（将军路）',
    day: 0, weeks: weeks(10, 11), start: 1125, end: 1230, colorIndex: 6, periods: '第9～10节' },
  { name: '信息论与编码理论', teacher: '王箭', location: 'D3102（将军路）',
    day: 1, weeks: weeks(9, 16), start: 480, end: 585, colorIndex: 1, periods: '第1～2节' },
  { name: '计算机网络', teacher: '夏正友', location: 'D1116（将军路）',
    day: 1, weeks: weeks(1, 10), start: 615, end: 720, colorIndex: 5, periods: '第3～4节' },
  { name: '计算机病毒与防治技术', teacher: '张睿', location: 'D3414（将军路）',
    day: 1, weeks: weeks(11, 16), start: 615, end: 720, colorIndex: 0, periods: '第3～4节' },
  { name: 'AI辅助可信编程', teacher: '刘艾', location: 'D3112（将军路）',
    day: 1, weeks: weeks(12, 16).concat([19]), start: 840, end: 945, colorIndex: 3, periods: '第5～6节' },
  { name: '马克思主义基本原理', teacher: '薛蓉', location: 'D3216（将军路）',
    day: 1, weeks: weeks(1, 11), start: 975, end: 1080, colorIndex: 7, periods: '第7～8节' },
  { name: '信息论与编码理论', teacher: '王箭', location: 'D3102（将军路）',
    day: 2, weeks: weeks(9, 16), start: 615, end: 720, colorIndex: 1, periods: '第3～4节' },
  { name: '密码学', teacher: '袁家斌、许娟、薛乔', location: '10303（将军路）',
    day: 2, weeks: weeks(1, 12), start: 840, end: 945, colorIndex: 4, periods: '第5～6节' },
  { name: 'AI辅助可信编程', teacher: '刘艾', location: 'D3112（将军路）',
    day: 2, weeks: weeks(12, 16).concat([19]), start: 975, end: 1080, colorIndex: 3, periods: '第7～8节' },
  { name: '计算机病毒与防治技术', teacher: '张睿', location: 'D3414（将军路）',
    day: 2, weeks: weeks(7, 10), start: 975, end: 1080, colorIndex: 0, periods: '第7～8节' },
  { name: '软件工程原理与应用 I', teacher: '张静宣', location: 'D3316（将军路）',
    day: 3, weeks: weeks(1, 12), start: 615, end: 720, colorIndex: 2, periods: '第3～4节' },
  { name: '大学体育（四）', teacher: '张伟', location: '体育中心羽毛球馆（将军路）',
    day: 3, weeks: weeks(4, 19), start: 975, end: 1080, colorIndex: 7, periods: '第7～8节' },
  { name: '计算机网络', teacher: '夏正友', location: 'D1116（将军路）',
    day: 4, weeks: weeks(1, 10), start: 480, end: 585, colorIndex: 5, periods: '第1～2节' },
  { name: 'AI辅助可信编程', teacher: '刘艾', location: 'D3112（将军路）',
    day: 4, weeks: weeks(12, 13), start: 615, end: 720, colorIndex: 3, periods: '第3～4节' },
  { name: '马克思主义基本原理', teacher: '薛蓉', location: 'D3216（将军路）',
    day: 4, weeks: weeks(1, 10), start: 615, end: 720, colorIndex: 7, periods: '第3～4节' },
  { name: '软件工程原理与应用课程设计', teacher: '张静宣', location: '信息类学科实验楼D12-A0103（将军路）',
    day: 4, weeks: [9], start: 790, end: 840, colorIndex: 2, periods: '午二' },
  { name: '软件工程原理与应用课程设计', teacher: '张静宣', location: '信息类学科实验楼D12-A0103（将军路）',
    day: 4, weeks: [9], start: 1125, end: 1285, colorIndex: 2, periods: '第9～11节' },
  { name: '计算机网络实验', teacher: '夏正友', location: '信息类学科实验楼D12-A0104（将军路）',
    day: 6, weeks: weeks(7, 8), start: 480, end: 720, colorIndex: 5, periods: '第1～4节' }
];

export function semesterWeek(weekStart: number): number {
  const week = (weekStart - SEMESTER_WEEK_START) / WEEK_MINUTES + 1;
  return Number.isInteger(week) && week >= 1 && week <= SEMESTER_WEEK_COUNT ? week : 0;
}

export function buildSemesterCourses(): Course[] {
  const result: Course[] = [];
  for (const rule of SEMESTER_COURSE_RULES) {
    for (const week of rule.weeks) {
      const day = SEMESTER_WEEK_START + (week - 1) * WEEK_MINUTES + rule.day * DAY_MINUTES;
      result.push({ id: 0, name: rule.name, teacher: rule.teacher, location: rule.location,
        colorIndex: rule.colorIndex, start: day + rule.start, end: day + rule.end });
    }
  }
  result.sort((a: Course, b: Course): number => a.start - b.start || a.end - b.end);
  return result;
}
