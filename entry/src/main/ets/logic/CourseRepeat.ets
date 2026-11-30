import { SEMESTER_WEEK_COUNT, SEMESTER_WEEK_START } from '../data/SemesterTimetable';
import type { Course } from '../model/PlannerModels';
import { DAY_MINUTES, startOfBeijingWeek, WEEK_MINUTES } from './BeijingTime';

export enum CourseRepeat {
  Every,
  Odd,
  Even
}

function parseWeek(text: string): number {
  const value = text.trim();
  if (!/^\d+$/.test(value)) {
    return NaN;
  }
  const week = Number(value);
  return week >= 1 && week <= SEMESTER_WEEK_COUNT ? week : NaN;
}

export function buildRepeatedCourses(course: Course, firstWeekText: string, lastWeekText: string,
  repeat: CourseRepeat): Course[] {
  const firstWeek = parseWeek(firstWeekText);
  const lastWeek = parseWeek(lastWeekText);
  if (Number.isNaN(firstWeek) || Number.isNaN(lastWeek)) {
    throw new Error(`请输入 1～${SEMESTER_WEEK_COUNT} 的整数周次。`);
  }
  if (firstWeek > lastWeek) {
    throw new Error('结束周不能早于开始周。');
  }

  const selectedWeek = startOfBeijingWeek(course.start);
  const startOffset = course.start - selectedWeek;
  const endOffset = course.end - selectedWeek;
  if (!Number.isInteger(course.start) || !Number.isInteger(course.end) || course.end <= course.start ||
    Math.floor(startOffset / DAY_MINUTES) !== Math.floor(endOffset / DAY_MINUTES)) {
    throw new Error('结束时间必须晚于开始时间，并且在同一天。');
  }

  const courses: Course[] = [];
  for (let week = firstWeek; week <= lastWeek; week++) {
    if (repeat === CourseRepeat.Every || (repeat === CourseRepeat.Odd && week % 2 === 1) ||
      (repeat === CourseRepeat.Even && week % 2 === 0)) {
      const weekStart = SEMESTER_WEEK_START + (week - 1) * WEEK_MINUTES;
      courses.push({ id: 0, name: course.name, teacher: course.teacher, location: course.location,
        colorIndex: course.colorIndex, start: weekStart + startOffset, end: weekStart + endOffset });
    }
  }
  if (courses.length === 0) {
    throw new Error('所选范围内没有符合重复规则的教学周。');
  }
  return courses;
}
