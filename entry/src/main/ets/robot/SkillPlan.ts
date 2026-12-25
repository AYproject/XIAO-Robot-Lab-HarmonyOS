import {
  ROBOT_ARM_POSE_MAX_MS,
  ROBOT_ARM_POSE_MIN_MS,
  RobotCapabilities,
  TurnDirection
} from './Protocol';

export const PLAN_MAX_STEPS = 8;
export const SKILL_MOVE_MIN_MM = 50;
export const SKILL_MOVE_MAX_MM = 1000;
export const SKILL_TURN_MIN_DEG = 5;
export const SKILL_TURN_MAX_DEG = 180;

export interface MoveForwardStep {
  skill: 'move_forward';
  distanceMm: number;
}

export interface MoveBackwardStep {
  skill: 'move_backward';
  distanceMm: number;
}

export interface RotateStep {
  skill: 'rotate';
  direction: TurnDirection;
  angleDeg: number;
}

export interface ArmPoseStep {
  skill: 'arm_pose';
  leftDeg: number;   // 0=放下贴身, 90=平举, 180=高高举起
  rightDeg: number;  // 0=放下贴身, 90=平举, 180=高高举起
  durationMs: number;
}

export interface PresetActionStep {
  skill: 'wave' | 'handshake' | 'open_arms' | 'home' | 'greeting' | 'spin' | 'dance';
}

export type RobotSkillStep = MoveForwardStep | MoveBackwardStep | RotateStep | ArmPoseStep | PresetActionStep;

export interface PlanValidationResult {
  valid: boolean;
  reason?: string;
}

export function buildAcceptancePlan(): RobotSkillStep[] {
  return [
    { skill: 'move_forward', distanceMm: 300 },
    { skill: 'rotate', direction: 'LEFT', angleDeg: 90 },
    { skill: 'wave' }
  ];
}

export function describeStep(step: RobotSkillStep): string {
  switch (step.skill) {
    case 'move_forward':
      return `前进 ${step.distanceMm} mm`;
    case 'move_backward':
      return `后退 ${step.distanceMm} mm`;
    case 'rotate':
      return `${step.direction === 'LEFT' ? '左转' : '右转'} ${step.angleDeg}°`;
    case 'arm_pose':
      return `摆臂(L${step.leftDeg}°/R${step.rightDeg}°)`;
    case 'wave':
      return '挥手';
    case 'handshake':
      return '握手';
    case 'open_arms':
      return '张开双臂';
    case 'home':
      return '收臂复位';
    case 'greeting':
      return '打招呼';
    case 'spin':
      return '转圈';
    case 'dance':
      return '跳舞';
  }
}

export function validateStep(step: RobotSkillStep, capabilities: RobotCapabilities): PlanValidationResult {
  if (step.skill === 'move_forward' || step.skill === 'move_backward') {
    if (!capabilities.hasDistanceMove) {
      return { valid: false, reason: '车端固件不支持公制移动 (缺少 DM)' };
    }
    if (!Number.isInteger(step.distanceMm) ||
      step.distanceMm < SKILL_MOVE_MIN_MM ||
      step.distanceMm > SKILL_MOVE_MAX_MM) {
      return {
        valid: false,
        reason: `移动距离须为 ${SKILL_MOVE_MIN_MM}..${SKILL_MOVE_MAX_MM} mm 的整数`
      };
    }
    return { valid: true };
  }
  if (step.skill === 'rotate') {
    if (!capabilities.hasTurnDeg) {
      return { valid: false, reason: '车端固件不支持角度转向 (缺少 TD)' };
    }
    if (step.direction !== 'LEFT' && step.direction !== 'RIGHT') {
      return { valid: false, reason: '转向方向非法' };
    }
    if (!Number.isInteger(step.angleDeg) ||
      step.angleDeg < SKILL_TURN_MIN_DEG ||
      step.angleDeg > SKILL_TURN_MAX_DEG) {
      return {
        valid: false,
        reason: `转向角度须为 ${SKILL_TURN_MIN_DEG}..${SKILL_TURN_MAX_DEG}° 的整数`
      };
    }
    return { valid: true };
  }
  if (step.skill === 'arm_pose') {
    if (!capabilities.hasArmPose) {
      return { valid: false, reason: '车端固件不支持自由摆臂 (缺少 AP)' };
    }
    if (!Number.isInteger(step.leftDeg) || step.leftDeg < 0 || step.leftDeg > 180 ||
      !Number.isInteger(step.rightDeg) || step.rightDeg < 0 || step.rightDeg > 180) {
      return { valid: false, reason: '手臂角度须为 0..180 的整数' };
    }
    if (!Number.isInteger(step.durationMs) ||
      step.durationMs < ROBOT_ARM_POSE_MIN_MS ||
      step.durationMs > ROBOT_ARM_POSE_MAX_MS) {
      return { valid: false, reason: `摆臂时长须为 ${ROBOT_ARM_POSE_MIN_MS}..${ROBOT_ARM_POSE_MAX_MS} ms 的整数` };
    }
    return { valid: true };
  }
  if (step.skill === 'wave' || step.skill === 'handshake' || step.skill === 'open_arms' ||
    step.skill === 'home' || step.skill === 'greeting' || step.skill === 'spin' || step.skill === 'dance') {
    return { valid: true };
  }
  return { valid: false, reason: '包含未注册技能' };
}

export function validatePlan(
  steps: RobotSkillStep[],
  capabilities: RobotCapabilities,
  allowEmpty: boolean = false
): PlanValidationResult {
  if (steps.length === 0) {
    return allowEmpty ? { valid: true } : { valid: false, reason: '计划为空' };
  }
  if (steps.length > PLAN_MAX_STEPS) {
    return { valid: false, reason: `步骤数超过上限 (${PLAN_MAX_STEPS})` };
  }
  for (let i = 0; i < steps.length; i++) {
    const check = validateStep(steps[i], capabilities);
    if (!check.valid) {
      return { valid: false, reason: `第 ${i + 1} 步非法：${check.reason ?? ''}` };
    }
  }
  return { valid: true };
}
