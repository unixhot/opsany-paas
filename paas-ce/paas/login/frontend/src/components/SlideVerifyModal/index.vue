<template>
	<a-modal v-model:open="visible" width="400px" :title="$t('captcha_title')" centered @cancel="onCancel">
		<div class="py-2">
			<div v-if="loading" class="text-center py-4">{{ $t("captcha_loading") }}</div>
			<template v-else-if="question">
				<div class="mb-3">
					<span>{{ $t("captcha_tip") }}</span>
					<span class="font-bold text-lg ml-1">{{ question }}</span>
				</div>
				<a-input
					v-model:value="answer"
					:placeholder="$t('captcha_placeholder')"
					allow-clear
					@pressEnter="onConfirm" />
			</template>
			<div v-else class="text-center py-4 text-red-500">{{ $t("captcha_load_fail") }}</div>
		</div>
		<template #footer>
			<a-button @click="load">{{ $t("captcha_refresh") }}</a-button>
			<a-button type="primary" :disabled="!question" @click="onConfirm">{{ $t("captcha_confirm") }}</a-button>
		</template>
	</a-modal>
</template>

<script setup>
// 🔴 F-17：原组件是纯前端的「滑块拼图」(vue3-slide-verify)，结果从不发给服务端，
//    后端也没法校验。现改为向服务端领取算术题 challenge，确认后把答案 + 签名 token
//    一起交给登录接口，由服务端校验（见 login_views.verify_captcha_challenge）。
import { getCaptcha } from "@/api/login";

const emit = defineEmits(["success", "fail"]);
const visible = ref(false);
const loading = ref(false);
const question = ref("");
const answer = ref("");
const captchaToken = ref("");

const load = () => {
	loading.value = true;
	question.value = "";
	answer.value = "";
	getCaptcha()
		.then(res => {
			const data = res.data || {};
			question.value = data.question || "";
			captchaToken.value = data.captcha_token || "";
		})
		.catch(() => {
			question.value = "";
		})
		.finally(() => {
			loading.value = false;
		});
};
const showModal = () => {
	visible.value = true;
	nextTick(load);
};
const refresh = () => {
	load();
};
const onConfirm = () => {
	if (!question.value || !String(answer.value || "").trim()) return;
	visible.value = false;
	emit("success", { captcha_token: captchaToken.value, verify_code: String(answer.value).trim() });
};
const onCancel = () => {
	visible.value = false;
	emit("fail");
};

defineExpose({
	showModal,
	refreshValidate: refresh,
});
</script>
<style scoped lang="less"></style>
