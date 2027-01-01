import request, { createAxiosInstance } from '@/utils/request';
import axios from 'axios';
import config from '@/config/defaultSetting';

//获取列表
//示例代码 示例使用cancelSource
export const getSession = (data = {}, config = { showMessage: true, useCancelToken: false }) => {
	const axiosConfig = { url: "session/", method: "get", params: data }
	const { request: axios, cancelSource } = createAxiosInstance();
	return config.useCancelToken ? {
		request: () => axios(axiosConfig),
		cancelSource
	} : request(axiosConfig)
}


//获取auth列表
export const getAuthConfig = (data = {}) => {
	const axiosConfig = { url: "login/api/v3/auth-config/", method: "get", params: data }
	return request(axiosConfig)
}


//登录接口
export const doLogin = (data = {}, config = { showMessage: true }) => {
	const axiosConfig = { url: "login/api/v3/login/", method: "post", data, ...config }
	return request(axiosConfig)
}

//获取企业微信二维码数据相关
export const getQywx = (data = {}) => {
	const axiosConfig = { url: "login/api/v3/qywx/", method: "get", params: data }
	return request(axiosConfig)
}

//检测登录态：返回 result:true 表示已登录（多标签页联动轮询用）
//注意：不走默认 request 实例——其拦截器按 code==200 判成功，而 is_login 已登录时返回 code="00"
export const getIsLogin = () => {
	return axios.get(config.baseUrl + "login/accounts/is_login/", {
		params: {
			url_app_code: "login",
			request_api_from: "web",
		},
	})
}

// 登录验证码 challenge（算术题；答案由服务端签名校验）
export const getCaptcha = (data = {}) => {
	const axiosConfig = { url: "login/api/v3/captcha/", method: "get", params: data }
	return request(axiosConfig)
}
