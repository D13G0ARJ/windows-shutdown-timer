package io.github.d13g0arj.apagadopro;

import android.os.Bundle;

import com.getcapacitor.BridgeActivity;

public class MainActivity extends BridgeActivity {
    @Override
    public void onCreate(Bundle savedInstanceState) {
        registerPlugin(ApagadoPlugin.class);
        super.onCreate(savedInstanceState);
    }
}
