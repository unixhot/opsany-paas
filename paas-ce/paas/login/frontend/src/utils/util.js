
/**
 * 判断字符串是否为合法的 URL
 * @param {string} string - 需要检测的字符串
 * @returns {boolean} - 如果是合法 URL 返回 true，否则返回 false
 */
export const isValidUrl = (string) => {
	try {
		// new URL() 会尝试解析字符串，如果格式不正确会抛出 TypeError 错误
		new URL(string);
		return true;
	} catch (err) {
		return false;
	}
}

/**
 * 登录成功后跳转，同时广播"登录完成"信号
 * 利用浏览器机制通知同源其他标签页（例如等待恢复的 SaaS 页面弹窗）：
 * 1. 写入 localStorage 标记 → 浏览器向其他标签页派发 storage 事件
 * 2. BroadcastChannel 直接广播消息（不支持时忽略，由通道 1 兜底）
 * @param {string} url - 登录成功后要跳转的地址（通常为 c_url 回跳地址）
 */
export const redirectAfterLogin = (url) => {
	// 标记本页正在自行跳转：BroadcastChannel 广播会发到同页其他监听实例（main.js 常驻 bc），
	// 收到后若再 reload/跳转会取消下面的 location.href 跳转（document 请求被 canceled、闪回登录页）
	window.__opsany_login_navigating = true;
	try {
		// 通道 1：写入时间戳标记，值每次必变才能保证触发其他标签页的 storage 事件
		localStorage.setItem("opsany_relogin_flag", String(Date.now()));
	} catch (err) {
		// localStorage 不可用时忽略广播，仅执行跳转
	}
	try {
		// 通道 2：BroadcastChannel 毫秒级广播（兼容性不及通道 1 但语义更直接）。
		// 消息保持 "login-complete" 字符串：workbench 等 SaaS 的 ReLoginModal 也监听本通道，
		// 按 e.data === "login-complete" 判断，改成对象会破坏联动。目标地址由各标签页自取自身登录页 URL 的 c_url 参数（同源 localStorage 共享会互相覆盖）
		const bc = new BroadcastChannel("opsany_relogin");
		bc.postMessage("login-complete");
		bc.close();
	} catch (err) {
		// 不支持 BroadcastChannel 时忽略，localStorage 通道兜底
	}
	window.location.href = url;
};