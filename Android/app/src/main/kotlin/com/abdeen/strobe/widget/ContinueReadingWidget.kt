package com.abdeen.strobe.widget

import android.content.Context
import android.content.Intent
import android.net.Uri
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.glance.GlanceId
import androidx.glance.GlanceModifier
import androidx.glance.action.clickable
import androidx.glance.appwidget.GlanceAppWidget
import androidx.glance.appwidget.GlanceAppWidgetReceiver
import androidx.glance.appwidget.action.actionStartActivity
import androidx.glance.appwidget.provideContent
import androidx.glance.background
import androidx.glance.layout.Column
import androidx.glance.layout.Spacer
import androidx.glance.layout.fillMaxSize
import androidx.glance.layout.height
import androidx.glance.layout.padding
import androidx.glance.text.FontWeight
import androidx.glance.text.Text
import androidx.glance.text.TextStyle
import androidx.glance.unit.ColorProvider
import com.abdeen.strobe.MainActivity
import com.abdeen.strobe.StrobeApplication
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

class ContinueReadingWidget : GlanceAppWidget() {
    override suspend fun provideGlance(context: Context, id: GlanceId) {
        val app = context.applicationContext as StrobeApplication
        val (upNext, preview) = withContext(Dispatchers.IO) {
            val docs = app.container.library.getAllDocuments()
            val item = app.container.library.upNextDocument(docs)
            val prev = item?.let { app.container.library.resumePreview(it) }.orEmpty()
            item to prev
        }

        val targetUri = if (upNext != null) {
            Uri.parse("strobe://read?document=${upNext.id}")
        } else {
            Uri.parse("strobe://library")
        }
        val intent = Intent(context, MainActivity::class.java).apply {
            action = Intent.ACTION_VIEW
            data = targetUri
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }

        provideContent {
            Column(
                modifier = GlanceModifier
                    .fillMaxSize()
                    .background(ColorProvider(android.graphics.Color.parseColor("#121212")))
                    .padding(14.dp)
                    .clickable(actionStartActivity(intent)),
            ) {
                Text(
                    text = "CONTINUE READING",
                    style = TextStyle(
                        color = ColorProvider(android.graphics.Color.parseColor("#FF3B30")),
                        fontSize = 10.sp,
                        fontWeight = FontWeight.Bold,
                    ),
                )
                Spacer(GlanceModifier.height(4.dp))
                Text(
                    text = upNext?.title ?: "Add a book to begin",
                    maxLines = 2,
                    style = TextStyle(
                        color = ColorProvider(android.graphics.Color.parseColor("#FAFAFA")),
                        fontSize = 16.sp,
                        fontWeight = FontWeight.Bold,
                    ),
                )
                if (preview.isNotBlank()) {
                    Spacer(GlanceModifier.height(4.dp))
                    Text(
                        text = preview,
                        maxLines = 2,
                        style = TextStyle(
                            color = ColorProvider(android.graphics.Color.parseColor("#A0A0A0")),
                            fontSize = 12.sp,
                        ),
                    )
                }
                if (upNext != null) {
                    Spacer(GlanceModifier.height(6.dp))
                    val pct = (upNext.progress * 100.0).toInt().coerceIn(0, 100)
                    Text(
                        text = "$pct% read",
                        style = TextStyle(
                            color = ColorProvider(android.graphics.Color.parseColor("#A0A0A0")),
                            fontSize = 11.sp,
                        ),
                    )
                }
            }
        }
    }
}

class ContinueReadingWidgetReceiver : GlanceAppWidgetReceiver() {
    override val glanceAppWidget: GlanceAppWidget = ContinueReadingWidget()
}
