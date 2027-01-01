import { createApp } from "vue";
import { createI18n } from "vue-i18n";
import Antd from "ant-design-vue";
import App from "./App.vue";
import "./style.css";
import "ant-design-vue/dist/reset.css";
import { setupI18n } from "./plugins/i18n";
import { getIsLogin } from "./api/login";

const app = createApp(App);
const i18n = setupI18n();

app.use(Antd);
app.use(i18n);
app.mount("#app");

// 多标签页登录联动：检测到"已登录"（广播接收 或 is_login 轮询）→ 跳到目标地址或刷新页面
// 通道 1：广播接收（密码/AD/LDAP/MFA 登录走前端跳转点，即时）
// 通道 2：is_login 轮询（覆盖 SSO/OAuth 等第三方登录——后端 302 不经前端广播，只能轮询检测）

// 从当前登录页 URL 的 c_url 参数还原跳转目标：每个标签页自取自用，避免不同平台同源共享 localStorage 互相覆盖
const getCurlUrlFromCurrentPage = () => {
	try {
		const c_url = new URLSearchParams(window.location.search).get("c_url");
		if (!c_url) return "";
		// 完整 URL（http/https 开头）原样返回；相对路径拼当前 origin 转成绝对地址
		if (/^https?:\/\//i.test(c_url)) return c_url;
		return window.location.origin + "/" + c_url.replace(/^\/+/, "");
	} catch {
		return "";
	}
};

// 统一"登录完成"处理：从当前登录页 URL 还原目标地址后跳转（每个标签页自取自用，跳回原平台），
// 拿不到目标地址时才退回 reload，靠后端 302 跳转
const handleLoginComplete = () => {
	// 本页自己登录成功正在跳转时不重复处理（redirectAfterLogin 已置标志），避免取消自身的 location.href 导航
	if (window.__opsany_login_navigating) return;
	// storage 事件与 BroadcastChannel 会同时到达，置标志去重，只跳一次
	window.__opsany_login_navigating = true;
	const url = getCurlUrlFromCurrentPage();
	if (url) {
		window.location.href = url;
	} else {
		window.location.reload();
	}
};

window.addEventListener("storage", e => {
	if (e.key === "opsany_relogin_flag" && e.newValue) {
		handleLoginComplete();
	}
});
try {
	const bc = new BroadcastChannel("opsany_relogin");
	bc.onmessage = e => {
		if (e.data === "login-complete") {
			handleLoginComplete();
		}
	};
} catch (e) {}

const pollIsLogin = async () => {
	try {
		const res = await getIsLogin();
		if (res.data.result === true) window.location.reload(); // result: true = 已登录
	} catch (e) {}
};
setInterval(pollIsLogin, 5000);
