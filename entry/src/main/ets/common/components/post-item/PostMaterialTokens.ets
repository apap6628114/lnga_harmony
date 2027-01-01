import { AppColors } from '../../constants/Constants'
import { UIMaterialManager } from '../../managers/UIMaterialManager'

/**
 * 楼层组件在两种承载面上的取色。
 *
 * - 页面实底：沿用 `AppColors` 应用暖色阶。
 * - 系统材质弹窗内容层：主/次/弱前景与分隔线、中性底一律改走系统自适应资源，
 *   不再把应用实底色带进系统材质（见 docs/IMMERSIVE_LIGHT_DESIGN.md §12.3）。
 */
export class PostMaterialTokens {
  /** 主正文前景。 */
  static textPrimary(material: boolean): ResourceColor {
    return material ? UIMaterialManager.adaptiveForeground : AppColors.textPrimary
  }

  /** 次要正文前景。 */
  static textSecondary(material: boolean): ResourceColor {
    return material ? UIMaterialManager.adaptiveSecondaryForeground : AppColors.textSecondary
  }

  /** 弱化文字前景。 */
  static textTertiary(material: boolean): ResourceColor {
    return material ? UIMaterialManager.adaptiveSecondaryForeground : AppColors.textTertiary
  }

  /** 弱化图标前景（系统材质下走次要图标语义资源）。 */
  static iconTertiary(material: boolean): ResourceColor {
    return material ? $r('sys.color.icon_secondary') : AppColors.textTertiary
  }

  /** 分隔线 / 描边。 */
  static divider(material: boolean): ResourceColor {
    return material ? $r('sys.color.comp_divider') : AppColors.separator
  }

  /** 次级中性底（评论气泡、附件占位、投票卡片等）。 */
  static surfaceSecondary(material: boolean): ResourceColor {
    return material ? $r('sys.color.comp_background_secondary') : AppColors.bgSecondary
  }

  /** 三级中性底（投票标题栏等）。 */
  static surfaceTertiary(material: boolean): ResourceColor {
    return material ? $r('sys.color.comp_background_secondary') : AppColors.bgTertiary
  }
}
