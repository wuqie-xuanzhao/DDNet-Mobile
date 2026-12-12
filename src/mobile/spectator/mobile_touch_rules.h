#ifndef MOBILE_SPECTATOR_MOBILE_TOUCH_RULES_H
#define MOBILE_SPECTATOR_MOBILE_TOUCH_RULES_H

#include <algorithm>
#include <cmath>

// 手机端触摸判定的纯规则：抽出来单独测，避免把阈值散落在状态机里。
namespace qm_mobile_touch
{
	// 面板外「点一下关闭」：位移够小、按住够短才算点击，滑动与系统手势不触发。
	inline bool OutsideTapClosesPanel(float MovedNormalized, long long HeldMilliseconds)
	{
		return MovedNormalized < 0.02f && HeldMilliseconds >= 0 && HeldMilliseconds < 400;
	}

	// 只在「恰好一根手指、且起手点在面板外」时才记候选：多指手势（三指截图）不参与。
	inline bool ShouldArmOutsideTap(int FingerCount, bool InsidePanel)
	{
		return FingerCount == 1 && !InsidePanel;
	}

	// HUD 编辑器缩放：按指针到元素中心的距离比例缩放，并夹在允许区间内。
	inline int ScaledPercentByDistance(int StartPercent, float StartDistance, float Distance, int Minimum, int Maximum)
	{
		if(StartDistance <= 0.0f)
			return std::clamp(StartPercent, Minimum, Maximum);
		const float Ratio = Distance / StartDistance;
		const int Scaled = static_cast<int>(static_cast<float>(StartPercent) * Ratio + 0.5f);
		return std::clamp(Scaled, Minimum, Maximum);
	}

	// 自由视角拖拽平滑：手指位移先进入目标点，画面位置以临界阻尼弹簧追目标；
	// 松手时沿当前速度把目标往前推一段，形成惯性滑行。
	// SmoothPercent：0 = 立即跟手（与旧 1:1 一致、无滑行）；100 = 最柔（滞后最大、滑行最远）。
	// 输入输出都是归一化屏幕坐标的相对位移（与 CTouchState::PanDelta 同口径）。
	class CDragSmoother
	{
		float m_TargetX = 0.0f;
		float m_TargetY = 0.0f;
		float m_PosX = 0.0f;
		float m_PosY = 0.0f;
		float m_VelX = 0.0f;
		float m_VelY = 0.0f;
		bool m_Dragging = false;
		bool m_Settled = true;

		void SnapToTarget()
		{
			m_PosX = m_TargetX;
			m_PosY = m_TargetY;
			m_VelX = 0.0f;
			m_VelY = 0.0f;
			m_Settled = true;
		}

	public:
		void Reset()
		{
			m_TargetX = 0.0f;
			m_TargetY = 0.0f;
			SnapToTarget();
			m_Dragging = false;
		}
		bool Settled() const { return m_Settled; }
		void AddDelta(float Dx, float Dy)
		{
			if(!std::isfinite(Dx) || !std::isfinite(Dy))
				return;
			m_TargetX += Dx;
			m_TargetY += Dy;
			if(Dx != 0.0f || Dy != 0.0f)
				m_Settled = false;
		}
		// 推进一帧并输出本帧实际应用的位移。Dragging 表示手指仍在画面上吸附。
		void Update(float Dt, int SmoothPercent, bool Dragging, float &OutDx, float &OutDy)
		{
			OutDx = 0.0f;
			OutDy = 0.0f;
			const int Smooth = std::clamp(SmoothPercent, 0, 100);
			if(Smooth == 0)
			{
				OutDx = m_TargetX - m_PosX;
				OutDy = m_TargetY - m_PosY;
				SnapToTarget();
				m_Dragging = Dragging;
				return;
			}
			if(!std::isfinite(Dt) || Dt <= 0.0f)
				return;
			// 松手沿手指速度滑行：目标按剩余速度前推，强度越大滑行越远，上限 0.8 屏。
			if(m_Dragging && !Dragging)
			{
				const float Glide = 0.08f + 0.22f * (Smooth / 100.0f);
				float Gx = m_VelX * Glide;
				float Gy = m_VelY * Glide;
				const float Length = std::sqrt(Gx * Gx + Gy * Gy);
				if(std::isfinite(Length) && Length > 0.8f)
				{
					Gx *= 0.8f / Length;
					Gy *= 0.8f / Length;
				}
				m_TargetX += Gx;
				m_TargetY += Gy;
				m_Settled = false;
			}
			m_Dragging = Dragging;
			// 平滑度越高固有频率越低：100 最柔跟随明显滞后，低值接近跟手。
			const float Omega = 30.0f - 23.0f * (Smooth / 100.0f);
			const float Steps = std::clamp(Dt / (1.0f / 240.0f), 1.0f, 32.0f);
			const int NumSteps = static_cast<int>(Steps + 0.5f);
			const float H = Dt / static_cast<float>(NumSteps);
			const float PrevX = m_PosX;
			const float PrevY = m_PosY;
			for(int i = 0; i < NumSteps; ++i)
			{
				const float Ax = Omega * Omega * (m_TargetX - m_PosX) - 2.0f * Omega * m_VelX;
				const float Ay = Omega * Omega * (m_TargetY - m_PosY) - 2.0f * Omega * m_VelY;
				m_VelX += Ax * H;
				m_VelY += Ay * H;
				m_PosX += m_VelX * H;
				m_PosY += m_VelY * H;
			}
			if(!std::isfinite(m_PosX) || !std::isfinite(m_PosY) || !std::isfinite(m_VelX) || !std::isfinite(m_VelY))
			{
				Reset();
				return;
			}
			OutDx = m_PosX - PrevX;
			OutDy = m_PosY - PrevY;
			const float ErrX = m_TargetX - m_PosX;
			const float ErrY = m_TargetY - m_PosY;
			if(ErrX * ErrX + ErrY * ErrY < 1e-8f && m_VelX * m_VelX + m_VelY * m_VelY < 4e-6f)
			{
				OutDx += ErrX;
				OutDy += ErrY;
				SnapToTarget();
			}
			else
				m_Settled = false;
		}
	};
} // namespace qm_mobile_touch

#endif
