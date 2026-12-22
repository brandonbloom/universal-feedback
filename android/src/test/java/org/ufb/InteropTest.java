package org.ufb;

import java.io.ByteArrayOutputStream;
import java.util.Collections;
import java.util.List;
import org.junit.Test;
import static org.junit.Assert.*;

public class InteropTest {
    @Test public void javaCaller() throws Exception {
        List<String> paths = Report.attachmentPaths(Collections.singletonList("a.txt"));
        Report report = new Report("Synthetic\n\n" + Report.place(paths.get(0)),
            Collections.singletonMap("app", "Sample"), Collections.singletonMap(paths.get(0), new byte[]{1}));
        report.writeTo(new ByteArrayOutputStream());
        Client client = new Client((method, url, type, body) -> {
            assertEquals("POST", method);
            assertEquals("application/zip", type);
            return new Answer(201, "{\"ref\": \"#1\"}".getBytes("UTF-8"));
        });
        assertEquals("#1", client.send(report, new Destination("https://example.org/feedback")).getRef());
    }
}
