<template>
	<div class="page-content">
		<header class="login-header">
			<!--
				品牌区：logo 只放 OpsAny 字标（纯图形，图片里不带任何文字），
				标语用语言包的文本渲染 —— 与官网 opsany.com 顶部一致。
				标语的文字化同时解决两个问题：图片里的英文标语无法翻译；换语言要重新做图。
			-->
			<div class="login-header__brand">
				<img class="login-header__logo" :src="logoSrc" alt="OpsAny" @error="handleLogoError" />
				<span class="login-header__divider" aria-hidden="true"></span>
				<span class="login-header__slogan">{{ $t("brand_slogan") }}</span>
			</div>
			<div class="login-header__right">
				<a class="login-header__link" href="/docs/">{{ $t("header_help") }}</a>
				<span class="login-header__sep"></span>
				<a-dropdown placement="bottomRight">
					<a class="login-header__link login-header__lang" @click.prevent>
						{{ menuList.find(item => item.key == locale)?.title }}
						<DownOutlined class="text-xs" />
					</a>
					<template #overlay>
						<a-menu @click="changeLocale">
							<a-menu-item v-for="item in menuList" :key="item.key">
								<div class="flex items-center">
									<img class="w-[18px] h-[18px] mr-1" :src="item.img" :alt="item.title" />
									<span>{{ item.title }}</span>
								</div>
							</a-menu-item>
						</a-menu>
					</template>
				</a-dropdown>
			</div>
		</header>

		<!-- 演示提示：只在 demo.opsany.com 显示，文案走 i18n 的 demo_tip 原文 -->
		<div v-if="showDemoTip" class="demo-strip">
			<span class="demo-strip__dot"></span>
			<span>{{ $t("demo_tip") }}</span>
		</div>

		<!--
			🔴 宽屏左右分栏、窄屏（≤1024px）自动收敛为单列居中。
			   两种形态由同一个 grid 容器承担，不再用两套坐标（历史上 absolute + top%
			   与 flex 居中并存，导致左右两侧中心差 80 多像素的「错位」）。
		-->
		<main class="login-main" :class="{ 'login-main--mfa': isMfaBind }">
			<!-- 左侧叙事：纯文字 + SVG，没有任何位图，文案全部来自语言包 -->
			<section class="narrative">
				<div class="eyebrow">
					<span class="live-dot"></span>
					<span>{{ $t("login_eyebrow") }}</span>
				</div>
				<h1 class="headline" v-html="$t('login_headline')"></h1>
				<p class="lede">{{ $t("login_lede") }}</p>

				<div class="metrics">
					<div class="metric">
						<span class="m-num">1<small>{{ $t("login_unit_min") }}</small></span>
						<span class="m-lab">{{ $t("login_m1") }}</span>
					</div>
					<div class="metric">
						<span class="m-num">5<small>{{ $t("login_unit_min") }}</small></span>
						<span class="m-lab">{{ $t("login_m2") }}</span>
					</div>
					<div class="metric">
						<span class="m-num">10<small>{{ $t("login_unit_min") }}</small></span>
						<span class="m-lab">{{ $t("login_m3") }}</span>
					</div>
					<div class="metric">
						<span class="m-num">99.99<small>%</small></span>
						<span class="m-lab">{{ $t("login_m4") }}</span>
					</div>
				</div>

				<svg class="signal" viewBox="0 0 540 104" preserveAspectRatio="none" aria-hidden="true">
					<defs>
						<linearGradient id="loginSparkStroke" x1="0" y1="0" x2="1" y2="0">
							<stop offset="0%" stop-color="#5d6b6f" stop-opacity=".28" />
							<stop offset="55%" stop-color="#5d6b6f" stop-opacity=".55" />
							<stop offset="100%" stop-color="#3a484c" stop-opacity=".7" />
						</linearGradient>
						<linearGradient id="loginSparkFill" x1="0" y1="0" x2="0" y2="1">
							<stop offset="0%" stop-color="#5d6b6f" stop-opacity=".14" />
							<stop offset="100%" stop-color="#5d6b6f" stop-opacity="0" />
						</linearGradient>
					</defs>

					<line class="grid-line" x1="0" y1="26" x2="540" y2="26" />
					<line class="grid-line" x1="0" y1="58" x2="540" y2="58" />
					<line class="grid-line" x1="0" y1="88" x2="540" y2="88" />

					<path
						class="spark-fill"
						fill="url(#loginSparkFill)"
						d="M0,78 C36,70 54,50 88,56 S144,74 174,48 S222,22 264,32 S324,66 362,48 S420,20 462,26 S520,42 540,34 L540,104 L0,104 Z" />
					<path
						class="spark"
						d="M0,78 C36,70 54,50 88,56 S144,74 174,48 S222,22 264,32 S324,66 362,48 S420,20 462,26 S520,42 540,34" />

					<g class="marker">
						<circle class="marker-pulse" cx="362" cy="48" r="2.6" fill="none" stroke="#0a8f5a" stroke-width="1.2" />
						<circle cx="362" cy="48" r="3" fill="#0a8f5a" />
						<circle cx="362" cy="48" r="6.5" fill="#0a8f5a" opacity=".12" />
					</g>

					<text class="sig-label" x="0" y="16">LIVE TELEMETRY</text>
					<text class="sig-label" x="540" y="16" text-anchor="end">P95 · 128MS</text>
				</svg>
			</section>

			<section class="authcol" :class="{ 'authcol--mfa': isMfaBind }">
				<div
					v-if="!loginFormData.google_auth_type || ['verify_google_auth'].includes(loginFormData.google_auth_type)"
					class="card">
					<template v-if="loginFormData.google_auth_type == 'verify_google_auth'">
						<ValiMfa :loginFormData="loginFormData" />
					</template>
					<template v-else>
						<h2 class="card-title">
							<a-skeleton-input v-if="loading" :active="true" />
							<span v-else>{{ loginTitle || $t("login_welcome") }}</span>
						</h2>
						<a-card :loading="loading" :bordered="false" :bodyStyle="{ padding: 0 }">
							<a-tabs class="login-tabs" v-model:activeKey="activeLoginKey" destroyInactiveTabPane>
								<a-tab-pane v-for="item in authList" :key="item.auth_type" :tab="item.auth_show_name">
									<component :is="item.componentKey" :authData="item" @switchLoginMode="switchLoginMode"></component>
								</a-tab-pane>
							</a-tabs>
						</a-card>
					</template>
					<div class="card-foot">
						<span>{{ $t("login_foot_tip") }}</span>
					</div>
				</div>
				<div
					v-else-if="['start_bind_google_auth', 'bind_google_auth'].includes(loginFormData.google_auth_type)"
					class="card card--mfa">
					<BindMfa :loginFormData="loginFormData" />
				</div>
			</section>
		</main>
	</div>
</template>

<script setup>
import Password from "./components/Password.vue";
import QYWX from "./components/QYWX.vue";
import LDAP from "./components/LDAP.vue";
import SSO from "./components/SSO.vue";
import IDaaS from "./components/IDaaS.vue";
import OAuth from "./components/OAuth.vue";
import AD from "./components/AD.vue";
import IAM from "./components/IAM.vue";
import DingTalk from "./components/DingTalk.vue";
import Feishu from "./components/Feishu.vue";
import BindMfa from "./components/BindMfa.vue";
import ValiMfa from "./components/ValiMfa.vue";
import { useUrlSearchParams } from "@vueuse/core";
import { getAuthConfig } from "@/api/login.js";
import config from "@/config/defaultSetting";
import { useI18nCookie } from "@/hooks/useI18nCookie";
import { useCookies } from "@vueuse/integrations/useCookies";

const { locale, setLocale } = useI18nCookie();
const loginTitle = ref("");
const loading = ref(false);
const loginFormData = ref({});
// MFA 绑定向导内容较宽（固定 580px），需要把登录卡片和右侧列一起加宽，避免撑出视口
const isMfaBind = computed(() =>
	["start_bind_google_auth", "bind_google_auth"].includes(loginFormData.value.google_auth_type)
);
const menuList = ref([
	{ key: "zh-CN", title: "简体中文", img: require("@/assets/zh_CN.png") },
	{ key: "zh-TW", title: "繁體中文", img: require("@/assets/zh_TW.png") },
	{ key: "en", title: "English", img: require("@/assets/en.png") },
]);
const loginTypeList = shallowRef([
	{ title: "密码登录", key: "1", componentKey: Password },
	{ title: "LDAP", key: "2", componentKey: LDAP },
	{ title: "企业微信", key: "3", componentKey: QYWX },
	{ title: "OAuth", key: "6", componentKey: OAuth },
	{ title: "AD", key: "7", componentKey: AD },
	{ title: "SSO", key: "8", componentKey: SSO },
	{ title: "IDaaS", key: "9", componentKey: IDaaS },
	{ title: "IAM", key: "10", componentKey: IAM },
	{ title: "钉钉", key: "11", componentKey: DingTalk },
	{ title: "飞书", key: "12", componentKey: Feishu },
]);
const authList = shallowRef([]);
const activeLoginKey = ref("1");
// demo 环境才显示演示提示（demo.opsany.com 之外一律不显示）
const showDemoTip = ref(window.location.hostname === "demo.opsany.com");
// 顶部 logo 由统一权限「登录设置」上传维护，这里按固定路径引用，不写死图片。
// 图片只承载 OpsAny 字标，标语文字在模板里用语言包渲染。
// 未上传过（新装环境 / 本地开发没有 uploads 目录）时 404，回落到底包里同一张字标，避免裂图。
const logoUploadUrl = config.baseUrlOfImg + "uploads/login/img/bk_login.png";
const logoBuiltin = require("@/assets/opsany-logo.png");
const logoSrc = ref(logoUploadUrl);
const handleLogoError = () => {
	if (logoSrc.value !== logoBuiltin) {
		logoSrc.value = logoBuiltin;
	}
};

const getAuthList = async () => {
	try {
		loading.value = true;
		const { data = [] } = await getAuthConfig({ auth_type: "all" });
		data.forEach(item => {
			if (loginTypeList.value.find(i => i.key == item.auth_type)) {
				item.componentKey = loginTypeList.value.find(i => i.key == item.auth_type).componentKey;
			}
		});
		authList.value = data;
		loginTitle.value = data[0] && data[0].title;
		// 如果配置了企业微信登录(auth_type="3")，动态加载企业微信SDK
		if (data.some(item => item.auth_type === "3")) {
			loadWwLoginScript();
		}
		const params = useUrlSearchParams("history");
		const auth_type = params.auth_type;
		if (authList.value.find(i => i.auth_type == auth_type)) return;
		activeLoginKey.value = data[0]?.auth_type || "1";
	} catch (error) {
		console.log(error);
	} finally {
		loading.value = false;
	}
};
const switchLoginMode = val => {
	//google_auth_type:
	//start_bind_google_auth: 开始绑定
	//bind_google_auth: 绑定并登录
	//verify_google_auth: 验证MFA

	loginFormData.value = val;
};

/**
 * 动态加载企业微信SSO SDK
 * 仅当接口返回 auth_type="3" 时调用
 */
const loadWwLoginScript = () => {
	// 防止重复加载
	if (window.WwLogin) return;
	const script = document.createElement("script");
	script.src = "https://rescdn.qqmail.com/node/ww/wwopenmng/js/sso/wwLogin-1.0.0.js";
	script.defer = true;
	document.head.appendChild(script);
};
const changeLocale = ({ key }) => {
	setLocale(key);
};
const setDefaultLocale = () => {
	const cookies = useCookies(["opsany_language"]);
	const currentCookie = cookies.get("opsany_language");
	if (!currentCookie) {
		locale.value = "zh-CN";
	}
};

onMounted(() => {
	setDefaultLocale();
	const params = useUrlSearchParams("history");
	const auth_type = params.auth_type;
	if (loginTypeList.value.find(i => i.key == auth_type)) {
		activeLoginKey.value = auth_type;
	}
	getAuthList();
});
</script>

<style scoped lang="less">
/* ============================================================
   登录页：宽屏左右分栏 / 窄屏单列居中
   · 背景纯 CSS（渐变 + 72px 细网格 + 中性光晕），不加载任何位图
   · 绿色只作点缀：主按钮、tab 激活线、呼吸点、波形端点
   ============================================================ */
.page-content {
	--brand: #0a8f5a;
	--brand-600: #087a4c;

	--ink: #101a1c;
	--ink-2: #3a484c;
	--muted: #6d7a7e;
	--faint: #98a4a8;

	--line: #e2e7e8;
	--line-soft: #edf1f1;

	--surface: #ffffff;

	--font-mono: ui-monospace, "SFMono-Regular", "Cascadia Mono", "JetBrains Mono", Consolas, monospace;

	position: fixed;
	inset: 0;
	overflow: auto;
	display: flex;
	flex-direction: column;
	box-sizing: border-box;
	color: var(--ink);
	font-family: "PingFang SC", "Hiragino Sans GB", "Microsoft YaHei", "Segoe UI", system-ui, sans-serif;
	background: linear-gradient(180deg, #fafbfb 0%, #f3f5f5 52%, #eceff0 100%);
	-webkit-font-smoothing: antialiased;

	/* 网格 + 光晕都用伪元素铺在底层，滚动时固定在视口 */
	&::before {
		content: "";
		position: fixed;
		inset: 0;
		z-index: 0;
		pointer-events: none;
		background-image:
			linear-gradient(to right, rgba(16, 26, 28, 0.05) 1px, transparent 1px),
			linear-gradient(to bottom, rgba(16, 26, 28, 0.05) 1px, transparent 1px);
		background-size: 72px 72px;
		-webkit-mask-image: radial-gradient(115% 95% at 50% 38%, #000 22%, transparent 76%);
		mask-image: radial-gradient(115% 95% at 50% 38%, #000 22%, transparent 76%);
	}

	&::after {
		content: "";
		position: fixed;
		inset: 0;
		z-index: 0;
		pointer-events: none;
		background:
			radial-gradient(1100px 780px at -260px -340px, rgba(160, 176, 182, 0.3), rgba(160, 176, 182, 0) 72%),
			radial-gradient(980px 760px at 108% 112%, rgba(146, 166, 174, 0.26), rgba(146, 166, 174, 0) 72%),
			linear-gradient(102deg, transparent 30%, rgba(255, 255, 255, 0.4) 46%, transparent 62%);
	}
}

/* ---------- 顶栏：白底独立一层 ---------- */
.login-header {
	position: relative;
	z-index: 2;
	flex: 0 0 auto;
	height: 64px;
	display: flex;
	align-items: center;
	justify-content: space-between;
	gap: 16px;
	padding: 0 clamp(20px, 4.2vw, 52px);
	background: #fff;
	border-bottom: 1px solid var(--line);

	/* 品牌区：字标 + 细分隔线 + 标语文本（标语来自语言包，可随语言切换） */
	&__brand {
		display: flex;
		align-items: center;
		gap: 12px;
		min-width: 0;
	}

	&__logo {
		display: block;
		height: 32px;
		width: auto;
		max-width: 40vw;
		object-fit: contain;
	}

	&__divider {
		flex: 0 0 auto;
		width: 1px;
		height: 16px;
		background: #d9e0e1;
	}

	&__slogan {
		font-size: 13.5px;
		line-height: 1;
		color: var(--ink-2);
		letter-spacing: 0.01em;
		white-space: nowrap;
	}

	&__right {
		display: flex;
		align-items: center;
		gap: 4px;
		font-size: 13.5px;
		white-space: nowrap;
	}

	&__link {
		color: var(--ink-2);
		text-decoration: none;
		padding: 7px 10px;
		border-radius: 8px;
		transition: background 0.18s ease, color 0.18s ease;

		&:hover {
			background: rgba(16, 26, 28, 0.045);
			color: var(--ink);
		}
	}

	&__lang {
		display: inline-flex;
		align-items: center;
		gap: 7px;
	}

	&__sep {
		width: 1px;
		height: 13px;
		margin: 0 4px;
		background: var(--line);
	}
}

/* ---------- 演示提示条 ---------- */
.demo-strip {
	position: relative;
	z-index: 1;
	flex: 0 0 auto;
	display: flex;
	align-items: center;
	justify-content: center;
	gap: 8px;
	min-height: 30px;
	padding: 6px 16px;
	font-size: 12.5px;
	line-height: 1.5;
	color: var(--muted);
	background: #fafbfb;
	border-bottom: 1px solid var(--line);

	&__dot {
		flex: 0 0 auto;
		width: 5px;
		height: 5px;
		border-radius: 50%;
		background: var(--brand);
		box-shadow: 0 0 0 3px rgba(10, 143, 90, 0.13);
	}
}

/* ---------- 主区：宽屏两列 ---------- */
.login-main {
	position: relative;
	z-index: 1;
	flex: 1 1 auto;
	width: 100%;
	max-width: 1240px;
	margin: 0 auto;
	padding: clamp(24px, 4vh, 44px) clamp(20px, 5vw, 40px) clamp(24px, 5vh, 52px);
	box-sizing: border-box;
	display: grid;
	grid-template-columns: minmax(0, 1fr) 396px;
	align-items: center;
	gap: clamp(40px, 5.2vw, 104px);
}

/* ---------- 左侧叙事 ---------- */
.narrative {
	max-width: 660px;
}

.eyebrow {
	display: inline-flex;
	align-items: center;
	gap: 9px;
	padding: 5px 11px 5px 10px;
	font-family: var(--font-mono);
	font-size: 10.5px;
	letter-spacing: 0.15em;
	text-transform: uppercase;
	color: var(--ink-2);
	background: rgba(255, 255, 255, 0.7);
	border: 1px solid rgba(16, 26, 28, 0.1);
	border-radius: 999px;
}

.live-dot {
	position: relative;
	width: 5px;
	height: 5px;
	border-radius: 50%;
	background: var(--brand);

	&::after {
		content: "";
		position: absolute;
		inset: -4px;
		border-radius: 50%;
		border: 1px solid rgba(10, 143, 90, 0.4);
		animation: loginPing 2.6s ease-out infinite;
	}
}

@keyframes loginPing {
	0% {
		transform: scale(0.55);
		opacity: 0.85;
	}
	70%,
	100% {
		transform: scale(1.7);
		opacity: 0;
	}
}

.headline {
	margin: 22px 0 0;
	font-size: clamp(30px, 3.25vw, 44px);
	line-height: 1.24;
	font-weight: 600;
	letter-spacing: -0.022em;
	color: var(--ink);

	/* 强调用中性下划线，不铺品牌色 */
	:deep(em) {
		font-style: normal;
		font-weight: 700;
		background-image: linear-gradient(
			180deg,
			transparent 66%,
			rgba(16, 26, 28, 0.14) 66%,
			rgba(16, 26, 28, 0.14) 94%,
			transparent 94%
		);
	}
}

.lede {
	margin: 16px 0 0;
	max-width: 620px;
	font-size: 14.5px;
	line-height: 1.85;
	color: var(--muted);
}

/* 指标条：数字等宽粗体、单位灰小字 */
.metrics {
	display: flex;
	align-items: stretch;
	margin-top: 34px;
	max-width: 540px;
}

.metric {
	padding: 0 24px;
	border-left: 1px solid var(--line);

	&:first-child {
		padding-left: 0;
		border-left: 0;
	}

	&:last-child {
		padding-right: 0;
	}
}

.m-num {
	display: block;
	font-family: var(--font-mono);
	font-size: 19px;
	font-weight: 600;
	letter-spacing: -0.01em;
	color: var(--ink);
	font-variant-numeric: tabular-nums;

	small {
		margin-left: 2px;
		font-size: 11px;
		font-weight: 500;
		color: var(--faint);
	}
}

.m-lab {
	display: block;
	margin-top: 5px;
	font-size: 11.5px;
	letter-spacing: 0.02em;
	color: var(--muted);
}

/* 波形：线条自己画出来，端点用品牌色点一下 */
.signal {
	margin-top: 26px;
	width: 100%;
	max-width: 540px;
	height: 104px;
	overflow: visible;

	.grid-line {
		stroke: rgba(16, 26, 28, 0.075);
		stroke-width: 1;
	}

	.spark {
		fill: none;
		stroke: url(#loginSparkStroke);
		stroke-width: 1.8;
		stroke-linecap: round;
		stroke-linejoin: round;
		stroke-dasharray: 1200;
		stroke-dashoffset: 1200;
		animation: loginDraw 2.3s cubic-bezier(0.22, 0.61, 0.36, 1) 0.3s forwards;
	}

	.spark-fill {
		opacity: 0;
		animation: loginFadeIn 0.9s ease 1.5s forwards;
	}

	.marker {
		opacity: 0;
		animation: loginFadeIn 0.6s ease 2.1s forwards;
	}

	.marker-pulse {
		animation: loginMarkerPulse 2.8s ease-out 2.4s infinite;
	}

	.sig-label {
		font-family: var(--font-mono);
		font-size: 9.5px;
		letter-spacing: 0.09em;
		text-transform: uppercase;
		fill: var(--faint);
	}
}

@keyframes loginDraw {
	to {
		stroke-dashoffset: 0;
	}
}

@keyframes loginFadeIn {
	to {
		opacity: 1;
	}
}

@keyframes loginMarkerPulse {
	0% {
		r: 2.6;
		opacity: 0.5;
	}
	75%,
	100% {
		r: 10;
		opacity: 0;
	}
}

/* ---------- 登录卡片 ---------- */
.authcol {
	justify-self: end;
	width: 396px;
	max-width: 100%;
}

.card {
	display: flex;
	flex-direction: column;
	min-height: 404px;
	padding: 32px 32px 22px;
	box-sizing: border-box;
	background: var(--surface);
	border: 1px solid var(--line);
	border-radius: 18px;
	box-shadow:
		0 1px 2px rgba(16, 26, 28, 0.04),
		0 24px 48px -24px rgba(16, 26, 28, 0.22),
		0 8px 20px -16px rgba(16, 26, 28, 0.12);
	animation: loginRise 0.7s cubic-bezier(0.22, 0.61, 0.36, 1) both;
}

@keyframes loginRise {
	from {
		opacity: 0;
		transform: translateY(14px);
	}
	to {
		opacity: 1;
		transform: none;
	}
}

.card-title {
	margin: 0 0 4px;
	font-size: 21px;
	line-height: 1.4;
	font-weight: 650;
	letter-spacing: -0.012em;
	color: var(--ink);
}

.card-foot {
	margin-top: auto;
	padding-top: 18px;
	text-align: center;
	font-size: 12px;
	color: var(--faint);
}

.card--mfa {
	min-height: 0;
}

/* MFA 绑定向导：卡片内容为 580px 宽（BindMfa），列宽同步加宽到 644px（含左右 32px 内边距） */
.login-main--mfa {
	grid-template-columns: minmax(0, 1fr) 644px;
}

.authcol--mfa {
	width: 644px;
}

/* ---------- antd 组件对齐新视觉 ---------- */
:deep(.ant-card:not(.ant-card-bordered)) {
	box-shadow: none;
	background: transparent;
}

:deep(.ant-card-body) {
	padding: 0;
}

:deep(.ant-tabs-nav) {
	margin: 18px 0 20px;
}

:deep(.ant-tabs-top > .ant-tabs-nav::before),
:deep(.ant-tabs-top > div > .ant-tabs-nav::before) {
	border-bottom: 1px solid var(--line-soft);
}

:deep(.ant-tabs-ink-bar) {
	height: 2px;
	border-radius: 2px;
	background: var(--brand);
}

:deep(.ant-tabs-tab) {
	padding: 0 0 12px;
	font-size: 14px;
	color: var(--muted);
}

:deep(.ant-tabs-tab + .ant-tabs-tab) {
	margin-left: 26px;
}

:deep(.ant-tabs-tab-active .ant-tabs-tab-btn) {
	color: var(--ink);
	font-weight: 600;
}

:deep(.ant-form-item) {
	margin-bottom: 12px;
}

/* 🔴 这里不能用 LESS 的 &-focused 拼接：:deep(...) 后接 & 会生成
   `:deep(.ant-input-affix-wrapper)-focused` 这种非法选择器，样式静默失效 */
:deep(.ant-input-affix-wrapper) {
	padding: 10px 12px;
	background: #f7f9f9;
	border-color: var(--line);
	border-radius: 10px;
	transition: border-color 0.18s ease, box-shadow 0.18s ease, background 0.18s ease;
}

:deep(.ant-input-affix-wrapper:hover) {
	border-color: #d2dadb;
}

:deep(.ant-input-affix-wrapper-focused) {
	background: #fff;
	border-color: var(--brand);
	box-shadow: 0 0 0 4px rgba(10, 143, 90, 0.09);
}

:deep(.ant-input) {
	background: transparent;
	font-size: 14px;
	color: var(--ink);
}

:deep(.ant-btn-primary) {
	height: 46px;
	font-size: 15px;
	font-weight: 600;
	background: var(--brand);
	border-color: var(--brand);
	box-shadow: none;
}

:deep(.ant-btn-primary:hover),
:deep(.ant-btn-primary:focus) {
	background: var(--brand-600);
	border-color: var(--brand-600);
}

/* Password 组件用了 shape="round"，这里统一成卡片同款圆角 */
:deep(.ant-btn-round) {
	border-radius: 10px;
}

:deep(.ant-btn-lg.ant-btn-round) {
	border-radius: 10px;
}

/* ---------- 响应式 ---------- */
@media (max-width: 1180px) {
	.login-main {
		grid-template-columns: minmax(0, 1fr) 380px;
		gap: 40px;
		padding: 32px 40px 44px;
	}

	.login-main--mfa {
		grid-template-columns: minmax(0, 1fr) minmax(0, 644px);
		gap: 32px;
		padding: 32px 24px 44px;
	}

	.headline {
		font-size: 30px;
	}

	.metrics,
	.signal {
		display: none;
	}
}

/* ≤1024px：单列居中，叙事收到卡片上方 */
@media (max-width: 1024px) {
	.login-main {
		grid-template-columns: minmax(0, 1fr);
		justify-items: center;
		align-content: center;
		gap: 28px;
		padding: 26px 20px 40px;
	}

	.narrative {
		display: flex;
		flex-direction: column;
		align-items: center;
		max-width: 560px;
		text-align: center;
	}

	.headline {
		margin-top: 16px;
		font-size: 28px;
	}

	.lede {
		max-width: 560px;
		font-size: 13.5px;
	}

	.metrics,
	.signal {
		display: none;
	}

	.authcol {
		justify-self: center;
		width: 100%;
		max-width: 396px;
	}

	.authcol--mfa {
		max-width: 644px;
	}

	.card {
		min-height: 0;
	}
}

@media (max-width: 900px) {
	.login-header {
		height: 58px;
	}
}

@media (max-width: 560px) {
	.login-header {
		&__sep,
		&__right .login-header__link:first-child {
			display: none;
		}

		/* 窄屏只留字标，标语与分隔线收起（与官网移动端一致） */
		&__divider,
		&__slogan {
			display: none;
		}

		&__logo {
			height: 26px;
		}
	}

	.demo-strip {
		font-size: 11.5px;
		text-align: center;
	}

	.headline {
		font-size: 24px;
	}

	.card {
		padding: 24px 22px 18px;
		border-radius: 16px;
	}
}
</style>
