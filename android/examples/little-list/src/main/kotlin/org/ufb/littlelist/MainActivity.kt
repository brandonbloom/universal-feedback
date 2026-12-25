package org.ufb.littlelist

import android.app.Activity
import android.content.Intent
import android.os.Bundle
import android.view.Menu
import android.view.MenuItem
import android.widget.ArrayAdapter
import android.widget.ListView

class MainActivity : Activity() {
    private lateinit var tasks: ListView

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        setContentView(R.layout.main)
        tasks = findViewById(R.id.tasks)
        tasks.adapter = ArrayAdapter(this, R.layout.task, resources.getStringArray(R.array.tasks))
    }

    override fun onCreateOptionsMenu(menu: Menu): Boolean {
        menuInflater.inflate(R.menu.main, menu)
        return true
    }

    override fun onOptionsItemSelected(item: MenuItem): Boolean {
        if (item.itemId != R.id.feedback) return super.onOptionsItemSelected(item)
        val status = (0 until tasks.count).joinToString("") {
            "[${if (tasks.isItemChecked(it)) "x" else " "}] ${tasks.getItemAtPosition(it)}\n"
        }
        startActivity(Intent(this, FeedbackActivity::class.java).putExtra(FeedbackActivity.STATUS, status))
        return true
    }
}
