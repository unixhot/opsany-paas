# -*- coding: utf-8 -*-
from django.urls import path

from esb_portal import views


urlpatterns = [
    path('<str:page_key>/', views.EsbEmbedView.as_view(), name='esb_embed'),
]
